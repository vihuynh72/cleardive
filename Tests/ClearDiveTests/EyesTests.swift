import AppKit
import DiveCore
import ScreenCaptureKit
import Testing
@testable import ClearDive

/// Hands over samples of its own in the shape in which macOS sends them, so nothing of the real screen is captured.
@Suite struct EyesTests {
    static let area = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let capture = Capture(newcomers: { _ in [1: "com.apple.Safari"] })

    /// A white picture with a black box, or none when it is not complete. `drawn` is what macOS says was drawn again.
    /// Both are in pixels of the picture.
    private func sample(_ status: SCFrameStatus = .complete, black box: CGRect = .zero,
                        drawn: CGRect = .zero) throws -> CMSampleBuffer {
        var sample = try CMSampleBuffer(dataBuffer: nil, formatDescription: nil, numSamples: 1,
                                        sampleTimings: [], sampleSizes: [])
        if status == .complete {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 1280, 831, kCVPixelFormatType_32BGRA, nil, &buffer)
            let image = try #require(buffer)
            CVPixelBufferLockBaseAddress(image, [])
            let start = CVPixelBufferGetBaseAddress(image)!, row = CVPixelBufferGetBytesPerRow(image)
            memset(start, 0xFF, row * 831)
            for y in Int(box.minY)..<Int(box.maxY) { memset(start + y * row + Int(box.minX) * 4, 0, Int(box.width) * 4) }
            CVPixelBufferUnlockBaseAddress(image, [])
            sample = try CMSampleBuffer(imageBuffer: image, formatDescription: .init(imageBuffer: image),
                                        sampleTiming: .init())
        }
        let notes = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as! [NSMutableDictionary]
        notes[0][SCStreamFrameInfo.status.rawValue] = status.rawValue
        notes[0][SCStreamFrameInfo.screenRect.rawValue] = Self.area.dictionaryRepresentation
        notes[0][SCStreamFrameInfo.dirtyRects.rawValue] = [drawn.dictionaryRepresentation]
        return sample
    }

    @Test func thePictureIsTheNewestFrame() throws {
        capture.take(try sample())
        capture.take(try sample(black: CGRect(x: 0, y: 0, width: 640, height: 831)))
        capture.take(try sample(.idle))
        let picture = try #require(capture.picture())
        #expect(picture.size == CGSize(width: 1280, height: 831))
        #expect(picture.area == Self.area)
        let image = try #require(NSBitmapImageRep(data: picture.jpeg))
        #expect(try #require(image.colorAt(x: 100, y: 400)).redComponent < 0.1)
        #expect(try #require(image.colorAt(x: 1000, y: 400)).redComponent > 0.9)
    }

    /// With one screen it is that one, also for a window that nobody can see.
    @Test func findsTheDisplayOfAWindow() {
        let main = CGMainDisplayID(), all = CGDisplayBounds(main)
        for window in [all, CGRect(x: all.midX, y: all.midY, width: 400, height: 300), .zero, CGRect(x: -90_000, y: 0, width: 400, height: 300)] {
            #expect(display(of: window) == main || NSScreen.screens.count > 1)
        }
    }

    @Test func thereIsNeverAnOldPicture() throws {
        #expect(capture.picture() == nil)
        capture.take(try sample())
        capture.take(try sample(.blank))
        #expect(capture.picture() == nil)
        capture.take(try sample())
        #expect(capture.picture() != nil)
        capture.close(ActionError.stopped)
        #expect(capture.picture() == nil)
        capture.take(try sample())
        #expect(capture.picture() == nil)
    }

    /// The last one is what a locked Mac says.
    @Test(arguments: [[2: "com.apple.Passwords"], [getpid(): "app.cleardive.ClearDive"], nil])
    func thereIsNoPictureOfWhatMustStayOut(apps: [pid_t: String]?) throws {
        let capture = Capture(newcomers: { _ in apps })
        capture.take(try sample())
        #expect(!capture.isOver)
        #expect(capture.picture() == nil)
        #expect(capture.isOver)
    }

    @Test func knowsPasswordManagers() {
        for identifier in ["com.apple.Passwords", "com.apple.Passwords.MenuBarExtra", "com.apple.keychainaccess",
                           "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
                           "org.keepassxc.keepassxc", "com.lastpass.LastPass", "com.dashlane.dashlanephonefinal",
                           "in.sinew.Enpass-Desktop", "com.nordsec.nordpass", "me.proton.pass.electron"] {
            #expect(Capture.staysOut(1, identifier), "\(identifier)")
        }
        for identifier in ["", "com.apple.Safari", "com.google.Chrome", "com.apple.systempreferences", "me.proton.mail"] {
            #expect(!Capture.staysOut(1, identifier), "\(identifier)")
        }
    }

    @Test func findsWhatLooksDifferentAndWhereItIs() throws {
        let strip = CGRect(x: 0, y: 290, width: 1280, height: 150)
        capture.take(try sample())
        capture.take(try sample(black: CGRect(x: 400, y: 300, width: 8, height: 8), drawn: strip))
        #expect(!capture.hasChanged(in: nil, since: 0))
        capture.take(try sample(black: CGRect(x: 100, y: 300, width: 400, height: 16), drawn: strip))
        // The line is 300 pixels down in the picture, which is 354 points down on the screen.
        #expect(capture.hasChanged(in: CGRect(x: 0, y: 340, width: 1512, height: 50), since: 0))
        #expect(!capture.hasChanged(in: CGRect(x: 0, y: 290, width: 1512, height: 50), since: 0))
        #expect(capture.rest(in: nil, since: 0) > 1)
    }

    @Test func aSilentStreamGivesNoPicture() async throws {
        capture.take(try sample())
        #expect(capture.picture() != nil)
        try await Task.sleep(for: .seconds(0.6))
        #expect(capture.picture() == nil && capture.isOver)
    }

    /// The shortest of five tries, because a busy machine can hold up any of them.
    private func time(_ work: () async throws -> Void) async throws -> Duration {
        var all: [Duration] = []
        for _ in 0..<5 {
            let start = ContinuousClock.now
            try await work()
            all.append(ContinuousClock.now - start)
        }
        return all.min()!
    }

    @Test func settlingTakesThePauseAfterAChange() async throws {
        #expect(try await time { await capture.settled(in: nil, within: .seconds(5)) } < .milliseconds(80))

        capture.take(try sample())
        capture.take(try sample(black: CGRect(x: 100, y: 300, width: 400, height: 16), drawn: CGRect(x: 0, y: 290, width: 1280, height: 150)))
        #expect(capture.hasChanged(in: nil, since: ProcessInfo.processInfo.systemUptime - 1))
        let start = ContinuousClock.now
        await capture.settled(in: nil, within: .seconds(5))
        #expect(ContinuousClock.now - start >= .milliseconds(90))

        let short = try await time {
            capture.take(try sample())
            await capture.settled(in: nil, within: .milliseconds(20))
        }
        #expect(short < .milliseconds(90))
    }
}
