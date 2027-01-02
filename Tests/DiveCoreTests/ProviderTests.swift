import Foundation
import Testing
@testable import DiveCore

@Suite struct ProviderTests {
    private func named(_ name: String) throws -> Provider { try #require(Provider.all.first { $0.name == name }) }

    @Test(arguments: [
        ("sk-or-v1-0", "OpenRouter"), ("AIzaSy0", "Google Gemini"), ("AQ.Ab0", "Google Gemini"), ("gsk_0", "Groq"), ("sk-ant-api03-0", "Claude API"),
        ("sk-proj-0", "OpenAI"), ("sk-svcacct-0", "OpenAI"), ("xai-0", "xAI"), ("tgp_v1_0", "Together"), ("fw_0", "Fireworks"), ("csk-0", "Cerebras"),
        // DeepSeek, Moonshot, old ones of OpenAI, and Mistral.
        ("sk-0", nil), ("0123456789abcdef", nil), ("", nil),
    ] as [(String, String?)])
    func seesWhoseKeyItIs(key: String, name: String?) { #expect(Provider.of(key: key)?.name == name) }

    @Test func isTheSameForItsModels() {
        for provider in Provider.all {
            let engine = Engine(name: "m", kind: provider.kind, address: provider.address, model: "m")
            #expect(provider.address.scheme == "https" && engine.provider == provider.id && engine.seller == provider.name)
        }
    }

    /// As OpenRouter, Mistral, DeepSeek, xAI and Moonshot write it, and as those do who only say the name.
    @Test func readsWhatAServerSaysAboutAModel() throws {
        let other: [String: Any] = ["id": "qwen/qwen3.8-27b", "name": "Qwen: Qwen3.8 27B", "architecture": ["input_modalities": ["text", "image"]],
                                    "reasoning": ["supported_efforts": ["xhigh", "medium", "low", "none"]]]
        for (about, name, effort, isBlind) in [
            (other, "Qwen3.8 27B", "none", false),
            (["id": "a", "name": "A", "capabilities": ["vision": false], "reasoning_efforts": ["low", "high"]], "A", "low", true),
            (["id": "b", "input_modalities": ["text"], "effort": ["supported_levels": ["high", "max"]]], "b", nil, true),
            (["id": "c", "supports_image_in": true, "capabilities": ["reasoning_effort": ["low"]]], "c", "low", false),
            (["id": "qwen-3.8-27b"], "Qwen3.8 27B", "none", false), (["id": "org/d"], "d", nil, nil),
        ] as [([String: Any], String, String?, Bool?)] {
            let engine = try #require(Engine(about, from: named("Mistral"), others: [Engine.short("qwen/qwen3.8-27b"): other]))
            #expect(engine.name == name && engine.effort == effort && engine.isBlind == isBlind, "\(name)")
        }
        for about in [["id": "whisper-large-v3"], ["id": "e", "capabilities": ["completion_chat": false]], ["id": "f:batch"], ["name": "g"]] as [[String: Any]] {
            #expect(try Engine(about, from: named("Mistral")) == nil)
        }
        // Groq has other levels than the model has elsewhere.
        #expect(try Engine(other, from: named("Groq"))?.efforts == ["none", "low", "medium", "high"])
        #expect(Engine.short("accounts/fireworks/models/kimi-k3p2-flash") == Engine.short("moonshotai/Kimi-K3.2-Flash"))
    }

    @Test(arguments: [
        (["low", "high", "max"], ["high", "high", "high"]), (["none", "low", "medium"], ["medium", "medium", "medium"]),
        (["low", "medium", "high", "xhigh"], ["medium", "high", "xhigh"]), (["none"], ["none", "none", "none"]), (nil, [nil, nil, nil]),
    ] as [([String]?, [String?])])
    func thinksAsHardAsItCan(levels: [String]?, efforts: [String?]) {
        let engine = Engine(name: "m", kind: .server, address: URL(string: "https://example.com")!, model: "m", effort: levels == ["none"] ? "none" : nil, efforts: levels)
        #expect(["medium", "high", "xhigh"].map { engine.thinking($0).effort } == efforts)
        #expect(Engine.claude(.claudeAPI)[2].thinking("xhigh").effort == "xhigh")
    }
}
