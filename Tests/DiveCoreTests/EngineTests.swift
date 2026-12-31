import Foundation
import Testing
@testable import DiveCore

@Suite struct EngineTests {
    private static func server(_ address: String, _ model: String = "m") -> Engine {
        Engine(name: model, kind: .server, address: URL(string: address)!, model: model)
    }

    /// Most of these are what the two recognizers wrote for computer voices.
    @Test(arguments: [
        ("claude-sonnet-5-6", ["sonnet", "Sonnet 5.6", "clawed"]),
        ("claude-sonnet-5-5", ["sonnet five point five", "Sonnet 5-5", "the 5.51.", "the five point five one"]),
        ("claude-haiku-5-5", ["haiku.", "the haiku one"]), ("claude-opus-5-6", ["Opus", "Opus 5-6", "Opus 56", "Op. 56"]),
        ("claude-fable-5-2", ["fable."]), ("gpt-6-luna", ["GPT-6 Lunar.", "GPT six Luna", "OpenAI", "Open AI", "open eye"]),
        ("gpt-6.1-terra", ["terror.", "GPT 6.1", "the 6.11."]), ("gpt-6.2-sol", ["soul.", "GPT 6.2 Saul"]),
        ("qwen3-vl:8b", ["Quen3", "Gwen three", "quin 3"]), ("gemma4:26b", ["Gemma", "gamma four", "Gemma 4 26 B"]),
        (nil, ["", "the model", "it", "5", "five", "56", "the plan", "the API", "dark mode", "Opus 5.5", "sonnet to write a poem"]),
    ] as [(String?, [String])])
    func findsAModelByWhatIsHeard(model: String?, spoken: [String]) {
        let engines = Engine.claude(.claudePlan) + Engine.claude(.claudeAPI) + Engine.openAI
            + ["qwen3-vl:8b", "gemma4:26b"].map { Self.server("http://localhost/v1", $0) }
        for said in spoken { #expect(Engine.named(said, in: engines)?.model == model, "\"\(said)\"") }
        #expect(Engine.named("haiku", in: engines)?.kind == .claudePlan && Engine.named("the haiku API", in: engines)?.kind == .claudeAPI)
    }

    @Test(arguments: [
        (true, ["https://api.anthropic.com/v1", "https://API.OpenAI.com/v1", "Http://LocalHost:1234/v1", "http://[::1]/v1"]),
        (false, ["https://example.com/v1", "https://localhost.example.com/v1", "https://api.openai.com@example.com/v1"]),
    ])
    func onlySomeMaySeeTheScreen(may: Bool, addresses: [String]) {
        for address in addresses { #expect(Self.server(address).maySeeScreen == may, "\(address)") }
        // Ollama passes these on to its cloud.
        for model in ["qwen3-vl:235b-cloud", "gemma4:Cloud", "gemma4:31b-CLOUD "] {
            #expect(!Self.server("http://127.0.0.1:11434/v1", model).maySeeScreen, "\(model)")
        }
    }
}
