import AVFoundation
import Testing
@testable import ClearDive

@Suite struct SpeechConverterTests {
    /// Plays a tone on one of the channels and returns how loud it comes out, as the highest sample.
    private func level(channels: Int, voiceOn voice: Int, rate: Double) throws -> Float {
        let layout = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)))
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, interleaved: false, channelLayout: layout)
        let converter = SpeechConverter()
        var out: [Float] = []
        for part in 0..<10 {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
            buffer.frameLength = 1024
            for channel in 0..<channels {
                for i in 0..<1024 {
                    let time = Double(part * 1024 + i) / rate
                    buffer.floatChannelData![channel][i] = channel == voice ? 0.2 * Float(sin(2 * .pi * 440 * time)) : 0
                }
            }
            out += converter.convert(buffer)
        }
        #expect(abs(Double(out.count) - 10_240 * 16_000 / rate) < 200)
        return out.map(abs).max() ?? 0
    }

    @Test(arguments: [(1, 0), (2, 1), (4, 2), (18, 17)]) func hearsAVoiceOnAnyChannel(channels: Int, voice: Int) throws {
        for rate in [44_100.0, 48_000, 96_000] {
            #expect(abs(try level(channels: channels, voiceOn: voice, rate: rate) - 0.2) < 0.02)
        }
    }
}
