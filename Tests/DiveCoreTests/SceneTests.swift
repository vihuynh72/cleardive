import CoreGraphics
import Foundation
import Testing
@testable import DiveCore

@Suite struct SceneTests {
    let scene = Scene(app: "Safari", title: "Home", controls: [
        Control(kind: "button", name: "Go", frame: CGRect(x: 100, y: 50, width: 40, height: 20)),
    ], picture: .init(jpeg: Data(), size: CGSize(width: 1280, height: 800), area: CGRect(x: 0, y: 0, width: 1600, height: 1000)))

    @Test func findsControlsAndPlaces() {
        #expect(scene.point(of: .control(1)) == CGPoint(x: 120, y: 60))
        #expect(scene.point(of: .control(0)) == nil)
        #expect(scene.point(of: .control(2)) == nil)
        #expect(scene.point(of: .place(x: 640, y: 400)) == CGPoint(x: 800, y: 500))
        #expect(scene.point(of: .place(x: 1280, y: 0)) == nil)
    }

    @Test func putsStepsIntoWords() throws {
        #expect(Step.click(.control(1)).summary(in: scene) == "Clicking Go")
        #expect(Step.click(.control(1), count: 2).summary(in: scene) == "Opening Go")
        #expect(Step.click(.place(x: 1, y: 1)).summary(in: scene) == "Clicking that spot")
        #expect(Step.type("one\ntwo").summary(in: scene) == "Typing one two")
        #expect(Step.type(String(repeating: "a", count: 90)).summary(in: scene).count == 46)
        #expect(Step.key(try KeyChord("cmd+t")).summary(in: scene) == "Pressing ⌘T")
    }
}
