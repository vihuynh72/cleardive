import Testing
@testable import ClearDive

@Suite struct InputDeviceTests {
    private let mac = InputDevice(id: 1, uid: "mac", name: "MacBook Pro Microphone", isBuiltIn: true)
    private let headset = InputDevice(id: 2, uid: "headset", name: "Headset", isBluetooth: true, isStandard: true)
    private let desk = InputDevice(id: 3, uid: "desk", name: "Desk Microphone", isStandard: true)

    @Test func listensWithTheMacWhenAHeadsetIsOn() {
        #expect(InputDevice.pick(from: [headset, mac], chosen: nil, isLidClosed: false) == mac)
        // The microphone of the Mac hears nothing then.
        #expect(InputDevice.pick(from: [headset, mac], chosen: nil, isLidClosed: true) == headset)
        // A Mac mini has none.
        #expect(InputDevice.pick(from: [headset], chosen: nil, isLidClosed: false) == headset)
    }

    @Test func leavesEverythingElseAsItIs() {
        #expect(InputDevice.pick(from: [desk, mac], chosen: nil, isLidClosed: false) == desk)
        #expect(InputDevice.pick(from: [headset, mac], chosen: "headset", isLidClosed: false) == headset)
        // What was chosen is not connected.
        #expect(InputDevice.pick(from: [desk, mac], chosen: "headset", isLidClosed: false) == desk)
        #expect(InputDevice.pick(from: [], chosen: nil, isLidClosed: false) == nil)
    }

    /// Siri listens all day on many Macs. FaceTime and Safari listen through a part of macOS.
    @Test(arguments: [("com.google.Chrome.helper", true), ("us.zoom.xos", true), ("com.apple.avconferenced", true), ("com.apple.WebKit.GPU", true),
                      ("com.apple.CoreSpeech", false), ("com.apple.corespeechd_system", false), ("", false)])
    func tellsACallFromTheMacItself(id: String, isCall: Bool) { #expect(InputDevice.isApp(id) == isCall) }
}
