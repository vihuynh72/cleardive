import AppKit
import AVFoundation
import DiveCore
import SwiftUI

enum SetupOutcome { case waiting, stuck, ready }

/// Opens the setup card, watches the permissions arrive, and closes the card when control has been proven.
@MainActor
final class SetupGuide: ObservableObject {
    @Published private(set) var report = PermissionReport(text: "")
    @Published private(set) var outcome = SetupOutcome.waiting
    /// Called before the card opens, because it covers whatever else the notch shows.
    var onOpen: () -> Void = {}
    private let notch: NotchModel
    private var watch: Task<Void, Never>?
    /// Reopening can only help when a permission arrived while this process ran, so it can never loop.
    private var sawMissing = false
    /// Each failed proof posts an event, so it is tried a few times and then left alone.
    private var proofsLeft = 3

    /// Kept on disk, because the app may be reopened halfway and must then still say "Ready".
    private var unfinished: Bool {
        get { UserDefaults.standard.bool(forKey: "setupUnfinished") }
        set { UserDefaults.standard.set(newValue, forKey: "setupUnfinished") }
    }

    init(notch: NotchModel) { self.notch = notch }

    func openIfNeeded() {
        Task {
            // The first time an app really looks at the screen, and every month or so after that, macOS asks the person
            // once more. That is better now than in the middle of a request.
            if Permissions.here().allowed.contains(.screen) {
                let eyes = Eyes()
                try? await eyes.start()
                eyes.stop()
            }
            await check()
            if !unfinished, report.next == nil, await Permissions.controlWorks() { return }
            open()
        }
    }

    func open() {
        guard watch == nil else { return }
        onOpen()
        unfinished = true
        outcome = .waiting
        proofsLeft = 3
        notch.state = .setup
        watch = Task {
            while !Task.isCancelled, await !finished() {
                try? await Task.sleep(for: .milliseconds(500))
            }
            if !Task.isCancelled { watch = nil }
        }
    }

    func close() {
        watch?.cancel()
        watch = nil
        unfinished = false
        notch.state = .asleep
    }

    func request(_ permission: Permission) {
        switch permission {
        case .control: CGRequestPostEventAccess()
        case .screen: CGRequestScreenCaptureAccess()
        case .microphone where AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined:
            // macOS asks right here, so there is no list to open.
            return AVCaptureDevice.requestAccess(for: .audio) { _ in }
        case .microphone: break
        }
        Permissions.openSettings(for: permission)
    }

    private func check() async {
        report = await Permissions.fresh()
        if report.next != nil { sawMissing = true }
    }

    /// One look at the permissions. True when there is nothing left to wait for.
    private func finished() async -> Bool {
        await check()
        guard !Task.isCancelled else { return true }
        guard report.next == nil else {
            outcome = .waiting
            return false
        }
        if Permissions.here().next != nil {
            if sawMissing, await reopen() { return true }
            outcome = .stuck
            return false
        }
        let works = await Permissions.controlWorks()
        guard !Task.isCancelled else { return true }
        outcome = works ? .ready : .stuck
        guard works else {
            proofsLeft -= 1
            return proofsLeft == 0
        }
        try? await Task.sleep(for: .seconds(2))
        if !Task.isCancelled { close() }
        return true
    }

    /// Hands over to a new copy of the app, which gets the new answers.
    private func reopen() async -> Bool {
        sawMissing = false
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        // The person is in System Settings; the new copy must not take their keyboard.
        options.activates = false
        guard !Task.isCancelled,
              (try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options)) != nil
        else { return false }
        NSApp.terminate(nil)
        return true
    }
}

/// Three permissions with a tick or an empty ring each, and what to do about the missing ones.
struct SetupCard: View {
    let report: PermissionReport
    let outcome: SetupOutcome
    let overrideList: Bool
    let request: (Permission) -> Void
    let later: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Three switches, once")
                .font(Font(Ink.sans(15, .semibold)))
                .accessibilityAddTraits(.isHeader)
            ForEach(Permission.allCases, id: \.self, content: row)
            Spacer(minLength: 0)
            footer
        }
        .foregroundStyle(Ink.ink)
        .padding(EdgeInsets(top: 10, leading: 26, bottom: 14, trailing: 26))
    }

    private func row(_ permission: Permission) -> some View {
        let title = permission.title(overrideList: overrideList)
        let allowed = report.allowed.contains(permission)
        return HStack(spacing: 12) {
            Rectangle()
                .fill(allowed ? Ink.ink : Ink.cells[0])
                .strokeBorder(allowed ? Ink.ink : Ink.muted)
                .frame(width: 12, height: 12)
                .accessibilityLabel(allowed ? "\(title), allowed" : "\(title), not allowed yet")
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Font(Ink.sans(13, .medium)))
                    .accessibilityHidden(true)
                if !allowed {
                    Text(report.advice(for: permission, overrideList: overrideList))
                        .font(Font(Ink.sans(11, .regular)))
                        .foregroundStyle(Ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if !allowed {
                Button("Open") { request(permission) }
                    .buttonStyle(PillStyle(main: permission == report.next))
                    .accessibilityLabel("Open \(title) in System Settings")
            }
        }
        .frame(minHeight: 34)
    }

    private var footer: some View {
        HStack {
            switch outcome {
            case .waiting: EmptyView()
            case .stuck:
                Text("Almost there. Quit Clear Dive and open it again.")
                    .font(Font(Ink.sans(11, .regular)))
                    .foregroundStyle(Ink.muted)
            case .ready:
                Text("Ready")
                    .font(Font(Ink.sans(13, .semibold)))
                    .foregroundStyle(Ink.onLime)
                    .padding(.horizontal, 6)
                    .background(Ink.lime)
            }
            Spacer(minLength: 0)
            if outcome != .ready {
                Button("Later", action: later)
                    .buttonStyle(PillStyle(main: false))
                    .accessibilityLabel("Finish the setup later")
            }
        }
        .frame(height: 26)
    }
}

private struct PillStyle: ButtonStyle {
    let main: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Font(Ink.sans(12, .semibold)))
            .foregroundStyle(main ? Ink.onLime : Ink.ink)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(main ? Ink.lime : Ink.hairline)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
