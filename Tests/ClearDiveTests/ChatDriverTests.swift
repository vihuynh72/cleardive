import DiveCore
import Foundation
import Synchronization
import Testing
@testable import ClearDive

/// Plays every server, by the path of a request, or by its path and body. Nothing leaves the test.
final class PretendServer: URLProtocol {
    struct Answer { var status = 200, text = "", isOver = true, wait: String?, error: URLError.Code? }
    /// For each path one after the other. The last one stays.
    static let answers = Mutex<[String: [Answer]]>([:]), asked = Mutex<[(headers: [String: String]?, body: String)]>([])
    /// Tells of every answer that somebody has cut off.
    static let (cuts, cut) = AsyncStream<Void>.makeStream()
    static let session = {
        let setup = URLSessionConfiguration.ephemeral
        setup.protocolClasses = [PretendServer.self]
        return URLSession(configuration: setup)
    }()
    private var isOpen = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { if isOpen { Self.cut.yield() } }

    override func startLoading() {
        var bytes = [UInt8](repeating: 0, count: 65_536), stream = request.httpBodyStream
        stream?.open()
        let length = stream?.read(&bytes, maxLength: bytes.count) ?? 0
        let path = request.url!.path, body = String(decoding: bytes[..<length], as: UTF8.self)
        Self.asked.withLock { $0.append((request.allHTTPHeaderFields, body)) }
        let answer = Self.answers.withLock { all in
            let key = all[path] == nil ? "\(path) \(body)" : path
            return all[key, default: []].count > 1 ? all[key]!.removeFirst() : all[key]?.first
        } ?? Answer(error: .cannotConnectToHost)
        if let error = answer.error { client?.urlProtocol(self, didFailWithError: URLError(error)); return }
        var headers = ["Content-Type": path == "/api/chat" ? "application/x-ndjson" : "text/event-stream"]
        headers["retry-after"] = answer.wait
        let head = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: headers)!
        if answer.status == 307 {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: "https://example.com/v1")!), redirectResponse: head)
        }
        client?.urlProtocol(self, didReceive: head, cacheStoragePolicy: .notAllowed)
        // Byte by byte, so that every character and every event is split.
        for byte in answer.text.utf8 { client?.urlProtocol(self, didLoad: Data([byte])) }
        isOpen = !answer.isOver
        if answer.isOver { client?.urlProtocolDidFinishLoading(self) }
    }
}

/// One after the other, because they share the pretend server.
@Suite(.serialized) struct ServerTests {
    private let key = "not-a-real-key", picture = Data("a picture".utf8), claude = Engine.claude(.claudeAPI), luna = Engine.openAI[0]
    private let elsewhere = Engine(name: "Big", kind: .server, address: URL(string: "https://api.example.com/v1")!, model: "b")

    private var asked: [String] { PretendServer.asked.withLock { $0.map(\.body) } }
    private func serve(_ answers: PretendServer.Answer...) {
        PretendServer.answers.withLock { $0 = ["/v1/messages": answers, "/v1/chat/completions": answers] }
        PretendServer.asked.withLock { $0 = [] }
    }
    private func chat(_ text: String, end: String? = nil) -> String {
        "data: {\"choices\":[{\"delta\":{\"content\":\"\(text)\"},\"finish_reason\":\(end.map { "\"\($0)\"" } ?? "null")}]}\r\n\r\n"
    }
    private func ask(_ engine: Engine) async throws -> String {
        try await ChatDriver(engine, key, PretendServer.session).look("Hello", picture: picture).reduce("", +)
    }

    @Test func readsBothKindsOfAnswer() async throws {
        serve(.init(text: ": a comment\n\n" + chat("type café ") + chat("🌊\u{2028}!") + chat("", end: "stop") + "data: [DONE]\n\n"))
        #expect(try await ask(luna) == "type café 🌊\u{2028}!")
        serve(.init(text: """
            event: message_start
            data: {"type":"message_start","message":{"content":[],"stop_reason":null}}
            data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Hm."}}
            data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"click #12"}}
            data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":7}}\n
            """))
        #expect(try await ask(claude[0]) == "click #12")
    }

    @Test func asksEachInItsOwnWay() throws {
        let talk = [("user", "One"), ("assistant", "look"), ("user", "Two")].map { ["role": $0, "content": $1] }
        let others = ["messages": [["role": "system", "content": Prompt.system]] + talk], cached = ["type": "ephemeral"]
        let marked = ["role": "assistant", "content": [["type": "text", "text": "look", "cache_control": cached]]] as [String: Any]
        let forClaude: [String: Any] = ["max_tokens": 16_000, "messages": [talk[0], marked, talk[2]],
                                        "system": [["type": "text", "text": Prompt.system, "cache_control": cached]]]
        for (engine, url, own) in [
            (luna, "https://api.openai.com/v1/chat/completions", ["reasoning_effort": "none", "store": false, "stream_options": ["include_usage": true]]),
            (elsewhere, "https://api.example.com/v1/chat/completions", [:]),
            (claude[0], "https://api.anthropic.com/v1/messages", ["output_config": ["effort": "low"]]),
            (claude[1], "https://api.anthropic.com/v1/messages", ["thinking": ["type": "between_tools"]]),
            (claude[2], "https://api.anthropic.com/v1/messages", ["thinking": ["type": "disabled"]]),
        ] as [(Engine, String, [String: Any])] {
            let isClaude = engine.kind == .claudeAPI, request = ChatDriver(engine, key, PretendServer.session).request(talk)
            let body = (isClaude ? forClaude : others).merging(own.merging(["model": engine.model, "stream": true]) { $1 }) { $1 }
            let headers = isClaude ? ["x-api-key": key, "anthropic-version": "2026-10-21"] : ["Authorization": "Bearer \(key)"]
            #expect(request.url?.absoluteString == url && request.timeoutInterval == 20)
            #expect(request.allHTTPHeaderFields == headers.merging(["Content-Type": "application/json"]) { $1 })
            #expect(try JSONSerialization.jsonObject(with: request.httpBody!) as? NSDictionary == body as NSDictionary)
        }
    }

    @Test func asksTwiceOnlyWhereThatHelps() async throws {
        for (first, isHelp) in [
            (.init(error: .networkConnectionLost), true), (.init(status: 529), true), (.init(status: 429, wait: "0"), true), (.init(), true),
            // It was slow already, it is busy for longer, or it would take the key elsewhere.
            (.init(error: .timedOut), false), (.init(status: 503, wait: "20"), false), (.init(status: 307), false),
            // It has begun to act, and half an answer is not a whole one.
            (.init(text: chat("a")), false), (.init(text: chat("a", end: "length")), false), (.init(text: chat("a", end: "error")), false),
        ] as [(PretendServer.Answer, Bool)] {
            serve(first, .init(text: chat("look", end: "eos")))
            #expect(await (try? ask(luna)) == (isHelp ? "look" : nil) && asked.count == (isHelp ? 2 : 1))
        }
        serve(.init(status: 500, wait: "0"))
        #expect(await (try? ask(luna)) == nil && asked.count == 2)
    }

    @Test func saysWhatIsWrongButNeverTheKey() async {
        for (engine, status, end, code, error) in [
            (luna, 401, nil, nil, .missing("OpenAI does not accept the key. Add a new one in the menu, under Model.")),
            (luna, 429, nil, nil, .limit("The limit of OpenAI is reached. Try again in 20 seconds.")),
            (luna, 404, nil, nil, .failed("OpenAI has no model called gpt-6-luna.")),
            (elsewhere, 404, nil, nil, .failed("api.example.com found nothing. Check the model and the address, which often ends in /v1.")),
            (claude[0], 400, nil, nil,
             .limit("The Claude API turned this down. Your credit or spend limit may be used up, see platform.claude.com.")),
            (luna, 200, nil, .timedOut, .failed("GPT-6 Luna took too long. Try again, or take another model.")),
            (luna, 200, nil, .notConnectedToInternet, .failed("GPT-6 Luna does not answer. Is this Mac online?")),
            (luna, 200, "content_filter", nil, .failed("GPT-6 Luna declined this.")),
        ] as [(Engine, Int, String?, URLError.Code?, DriverError)] {
            serve(.init(status: status, text: chat("Incorrect API key: \(key)", end: end), wait: "20", error: code))
            await #expect(throws: error) { try await ask(engine) }
        }
        let source = ChatSource(engine: luna, session: PretendServer.session, key: { nil }, isTrusted: { false })
        let missing = DriverError.missing("There is no key for OpenAI. Add one in the menu, under Model.")
        await #expect(throws: missing) { try await source.next() }
    }

    @Test func aPictureGoesOnlyWhereItMay() async {
        serve(.init(text: chat("look", end: "stop")))
        // Getting ready sends no question, so it costs nothing.
        await ChatSource(engine: luna, session: PretendServer.session, key: { key }, isTrusted: { false }).warmUp()
        #expect(asked == [""])
        for (engine, may) in [(luna, true), (claude[0], true), (elsewhere, false)] {
            _ = try? await ask(engine)
            #expect(asked.last!.contains(picture.base64EncodedString()) == may && asked.last!.contains("is not shown") != may)
        }
    }

    @Test(.timeLimit(.minutes(1))) func letsGoAtOnceAndKeepsWhatWasSaid() async throws {
        serve(.init(text: chat("click #3") + chat("click #4"), isOver: false))
        let driver = ChatDriver(luna, key, PretendServer.session), start = ContinuousClock.now
        for try await _ in driver.look("One", picture: picture) { break }
        for await _ in PretendServer.cuts { break }
        var second = driver.look("Two", picture: picture).makeAsyncIterator()
        _ = try await second.next()
        #expect(asked[1].contains(#"{"content":"One\n(This picture is not shown.)","role":"user"}"#) && asked[1].contains("click #3"))
        #expect(asked[1].components(separatedBy: "data:image/jpeg;base64,").count == 2)
        // Somebody still waits for the second answer when the third question comes.
        let third = driver.look("Three", picture: nil)
        for await _ in PretendServer.cuts { break }
        withExtendedLifetime((second, third)) { #expect(start.duration(to: .now) < .seconds(10)) }
    }
}
