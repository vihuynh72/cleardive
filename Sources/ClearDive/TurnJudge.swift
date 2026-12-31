import CoreML

/// Hears from the sound of a voice, not from the words, whether a sentence is over. The model is turn-1-mini by
/// p99lab, turned into Core ML; THIRD_PARTY_NOTICES.md says more. It runs on this Mac.
struct TurnJudge: @unchecked Sendable {
    /// The model looks back 8.3 seconds.
    static let window = 133_120
    private let model: MLModel

    init() throws {
        // In the app the model lies in its resources, in tests in the bundle that SwiftPM makes.
        let url = Bundle.main.url(forResource: "TurnJudge", withExtension: "mlmodelc")
            ?? Bundle.module.url(forResource: "TurnJudge", withExtension: "mlmodelc")
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        let options = MLModelConfiguration()
        // An answer takes a few milliseconds on the processor, and the Neural Engine stays free for the recognizer.
        options.computeUnits = .cpuOnly
        model = try MLModel(contentsOf: url, configuration: options)
    }

    /// How likely it is, from 0 to 1, that the sentence is over. `sound` is all of it so far at 16 kHz, with the
    /// silence at its end. A failure gives 0, and then a long silence still ends the sentence.
    func sure(_ sound: [Float]) -> Float {
        guard let input = try? MLMultiArray(shape: [1, Self.window as NSNumber], dataType: .float32) else { return 0 }
        let last = sound.suffix(Self.window)
        input.withUnsafeMutableBufferPointer(ofType: Float.self) { samples, _ in
            samples.update(repeating: 0)
            _ = samples.suffix(last.count).update(fromContentsOf: last)
        }
        let answer = try? model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["sound": input]))
        return answer?.featureValue(for: "over")?.multiArrayValue?[0].floatValue ?? 0
    }
}
