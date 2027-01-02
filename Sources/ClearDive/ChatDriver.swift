import DiveCore
import Foundation
import Synchronization

/// Starts conversations with the Claude API, OpenAI, Ollama and any other server that speaks OpenAI's chat completions.
final class ChatSource: DriverSource {
    private let engine: Engine, session: URLSession, key: @Sendable () -> String?, isTrusted: @Sendable () -> Bool, system: String, spending: Spending?
    private let lastWarmUp = Mutex<ContinuousClock.Instant?>(nil)

    /// The key is read for each conversation, so that a new one counts at once. `isTrusted` is the person's word that a
    /// server elsewhere may see the screen. It is asked for with each picture, because they can take it back at any time.
    init(engine: Engine, session: URLSession, key: @escaping @Sendable () -> String?, isTrusted: @escaping @Sendable () -> Bool, system: String = Prompt.system, spending: Spending? = nil) {
        (self.engine, self.session, self.key, self.isTrusted, self.system, self.spending) = (engine, session, key, isTrusted, system, spending)
    }

    func warmUp() async {
        // This is asked for with every sentence, but models stay loaded and connections open for longer than a minute.
        let isWarm = lastWarmUp.withLock { last in
            if let last, last.duration(to: .now) < .seconds(60) { return true }
            last = .now
            return false
        }
        if isWarm { return }
        // Elsewhere this only opens the connection, which costs nothing and needs no key.
        var request = URLRequest(url: engine.address)
        request.httpMethod = "HEAD"
        // A model on this Mac has to be loaded. Any question does that, and the first byte shows that it is there.
        if engine.isOnThisMac { request = ChatDriver(engine, key(), session).request([["role": "user", "content": "Ready?"]]) }
        guard let bytes = try? await session.bytes(for: request, delegate: NoDetours()).0 else { return }
        _ = try? await bytes.first { _ in true }
        bytes.task.cancel()
    }

    func next() async throws -> any Driver {
        let key = key()
        guard key != nil || engine.kind == .server else { throw engine.missingKey }
        return ChatDriver(engine, key, session, isTrusted, system, spending)
    }
}

/// One conversation. These servers remember nothing, so all of it goes along with every look, but only the newest picture.
final class ChatDriver: Driver {
    /// The server said no, or its answer ended for another reason than being whole.
    private enum Trouble: Error { case refused(HTTPURLResponse), cutOff(String?) }

    private let engine: Engine, key: String?, session: URLSession, isTrusted: @Sendable () -> Bool, system: String, spending: Spending?
    /// What was said so far, without pictures, and what has come of the newest answer.
    private let talk = Mutex<(messages: [[String: Any]], answer: String, work: Task<Void, Never>?)>(([], "", nil))

    init(_ engine: Engine, _ key: String?, _ session: URLSession, _ isTrusted: @escaping @Sendable () -> Bool = { false }, _ system: String = Prompt.system, _ spending: Spending? = nil) {
        (self.engine, self.key, self.session, self.isTrusted, self.system) = (engine, key, session, isTrusted, system)
        self.spending = engine.isFree ? nil : spending
    }

    func look(_ message: String, picture: Data?) -> AsyncThrowingStream<String, Error> {
        let (stream, out) = AsyncThrowingStream<String, Error>.makeStream()
        // Here the picture would leave the Mac, so here it is dropped when the engine may not see the screen, or cannot.
        let shown = engine.isBlind != true && (engine.maySeeScreen || isTrusted()) ? picture : nil
        let kept = question(picture == nil ? message : message + "\n(This picture is not shown.)")
        talk.withLock { talk in
            talk.work?.cancel()
            // Nothing may be empty, so an answer that was cut off before its first word is a wish to look again.
            let last = talk.answer.contains { !$0.isWhitespace } ? talk.answer : "look"
            if let look = talk.messages.last?["content"] as? String {
                if engine.isOnThisMac { talk.messages[talk.messages.count - 1] = question(shorten(look, after: last)) }
                talk.messages.append(["role": "assistant", "content": last])
            }
            let request = request(talk.messages + [shown == nil ? kept : question(message, shown)])
            talk.messages.append(kept)
            talk.answer = ""
            let work = Task {
                do {
                    try spending?.check()
                    try await answer(request) { piece in
                        // What comes after a cancel does not count any more, not in the conversation either.
                        self.talk.withLock { if !Task.isCancelled { $0.answer += piece } }
                        out.yield(piece)
                    }
                    out.finish()
                } catch { out.finish(throwing: Task.isCancelled ? CancellationError() : error) }
            }
            out.onTermination = { _ in work.cancel() }
            talk.work = work
        }
        return stream
    }

    func end() { talk.withLock { $0.work?.cancel() } }

    /// An old list of controls counts no more, and a model on this Mac has little room. Only what was used of it stays.
    private func shorten(_ look: String, after answer: String) -> String {
        let used = answer.split { !$0.isNumber }, lines = look.split(separator: "\n")
        return lines.filter { $0.first?.isNumber != true || used.contains($0.prefix(while: \.isNumber)) }.joined(separator: "\n")
    }

    private func question(_ text: String, _ picture: Data? = nil) -> [String: Any] {
        guard let data = picture?.base64EncodedString() else { return ["role": "user", "content": text] }
        if engine.isOllama { return ["role": "user", "content": text, "images": [data]] }
        let image = engine.kind == .claudeAPI ? ClaudeAPI.image(data)
            : ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(data)"]]
        return ["role": "user", "content": [image, ["type": "text", "text": text]]]
    }

    func request(_ messages: [[String: Any]]) -> URLRequest {
        let isClaude = engine.kind == .claudeAPI, path = isClaude ? "messages" : "chat/completions"
        let url = engine.isOllama ? URL(string: "/api/chat", relativeTo: engine.address)! : engine.address.appending(path: path)
        // For that long there may be no byte. A model on this Mac may have to be loaded first, and some say nothing while they think hard.
        var request = URLRequest(url: url, timeoutInterval: system != Prompt.system ? 300 : engine.isOnThisMac ? 100 : 20)
        request.httpMethod = "POST"
        request.allHTTPHeaderFields = isClaude ? ClaudeAPI.headers(key) : key.map { ["Authorization": "Bearer \($0)"] }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = isClaude ? ClaudeAPI.body(messages, engine, system) : body(messages)
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
        return request
    }

    private func body(_ messages: [[String: Any]]) -> [String: Any] {
        let messages = [["role": "system", "content": system]] + messages
        var body: [String: Any] = ["model": engine.model, "stream": true, "messages": messages]
        if engine.isOllama {
            // On most Macs it has room for 4,096 tokens unless told otherwise, and drops the request without a word to fit in.
            body.merge(["options": ["num_ctx": 16_384], "truncate": false, "shift": false]) { $1 }
            body["think"] = engine.effort.map { $0 == "none" ? false : $0 as Any }
        } else if engine.seller == "Together", engine.effort == "none" { body["reasoning"] = ["enabled": false] } else { body["reasoning_effort"] = engine.effort }
        // Left out it means yes for some accounts, and OpenAI would keep the pictures of the screen.
        if engine.kind == .openAI { body["store"] = false }
        // The others that are known say what was used unasked.
        if ["OpenAI", "Google Gemini", "xAI", "DeepSeek", "Moonshot", "Cerebras"].contains(engine.seller) { body["stream_options"] = ["include_usage": true] }
        return body
    }

    /// Asks a second time when nothing was said yet and the trouble may be over in a moment.
    private func answer(_ request: URLRequest, isSecond: Bool = false, _ say: (String) -> Void) async throws {
        var hasBegun = false
        do { try await read(request) { hasBegun = true; say($0) } } catch {
            let (words, pause) = explain(error)
            guard let pause, !hasBegun, !isSecond else { throw words }
            try await Task.sleep(for: .seconds(pause))
            try await answer(request, isSecond: true, say)
        }
    }

    private func read(_ request: URLRequest, _ say: (String) -> Void) async throws {
        let (bytes, response) = try await session.bytes(for: request, delegate: NoDetours()), head = response as! HTTPURLResponse
        guard head.statusCode == 200 else { throw Trouble.refused(head) }
        var line: [UInt8] = [], end: String?, usage: [String: Any] = [:], length = 0
        // What an answer that was cut off has used costs too. At least three letters make a token, and a picture is a few thousand.
        let size = talk.withLock { $0.messages.reduce(system.utf8.count) { $0 + (($1["content"] as? String)?.utf8.count ?? 0) } } / 3 + 3000
        defer { spending?.add(engine.cost(of: usage, least: (size, length / 3), isWhole: end != nil)) }
        for try await byte in bytes {
            guard byte == UInt8(ascii: "\n") else { line.append(byte); continue }
            defer { line = [] }
            // Ollama writes nothing but JSON. For the others a line of it begins with "data:".
            let data = Data(line.starts(with: "data:".utf8) ? line[5...] : line[...])
            guard let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            // The piece is in the first of the choices. The Claude API has it at the top, and Ollama calls it a message.
            let choice = (event["choices"] as? [[String: Any]])?.first
            let piece = ((choice ?? event)["delta"] ?? event["message"]) as? [String: Any]
            // Claude tells what went in when it begins, and Groq puts it into a box of its own.
            for box in [event, event["message"], choice, event["x_groq"]] { usage.merge((box as? [String: Any])?["usage"] as? [String: Any] ?? [:]) { $1 is NSNull ? $0 : $1 } }
            length += ["content", "text", "thinking", "reasoning", "reasoning_content"].reduce(0) { $0 + ((piece?[$1] as? String)?.utf8.count ?? 0) }
            let content = piece?["text"] ?? piece?["content"]
            // Mistral sends a list of parts while it thinks, and only those with a text are the answer.
            if let text = content as? String ?? (content as? [[String: Any]])?.compactMap({ $0["text"] as? String }).joined(), !text.isEmpty { say(text) }
            end = (piece?["stop_reason"] ?? choice?["finish_reason"] ?? event["done_reason"]) as? String ?? end
        }
        // Half a line must not pass for a whole one: "click #1" may have been on its way to "click #12".
        guard let end, ["stop", "end_turn", "eos"].contains(where: { end.contains($0) }) else { throw Trouble.cutOff(end) }
    }

    /// What to tell the person, and after how many seconds a second try can help.
    /// What the server wrote is not passed on, because it can repeat a part of the key.
    private func explain(_ error: Error) -> (words: DriverError, pause: Int?) {
        let name = engine.name, provider = engine.seller, question = engine.isOnThisMac ? "Is its server running?" : "Is this Mac online?"
        switch error {
        case URLError.timedOut: return (.failed("\(name) took too long. Try again, or take another model."), nil)
        case let error as URLError:
            // The server may just have closed the connection that it kept since the last look.
            return (.failed("\(name) does not answer. \(question)"), error.code == .networkConnectionLost ? 0 : nil)
        case Trouble.cutOff("refusal"), Trouble.cutOff("content_filter"): return (.failed("\(name) declined this."), nil)
        case Trouble.refused(let head):
            let code = head.statusCode, seconds = head.value(forHTTPHeaderField: "retry-after").flatMap(Int.init)
            let wait = seconds.flatMap { $0 > 2 ? " Try again in \($0) seconds." : nil }
            let words: DriverError = switch code {
            case 401, 403: .missing("\(provider) does not accept the key. Add a new one in the menu, under Model.")
            case 402, 429: .limit("The limit of \(provider) is reached.\(wait ?? "")")
            // It says the same when there is no credit left, or when the person's own spend limit is reached.
            case 400 where engine.kind == .claudeAPI:
                .limit("The Claude API turned this down. Your credit or spend limit may be used up, see platform.claude.com.")
            case 400 where engine.isOnThisMac: .failed("\(name) cannot take this. It has to \(engine.isBlind == true ? "" : "see pictures and ")hold 16,000 tokens.")
            case 404 where engine.kind == .server && !engine.isOllama, 300..<400:
                .failed("\(provider) found nothing. Check the model and the address, which often ends in /v1.")
            case 404: .failed("\(provider) has no model called \(engine.model).")
            case 500...: .failed("\(name) is not available (\(code)).\(wait ?? " Try again, or take another model.")")
            default: .failed("\(name) turned this down (\(code)). Take another model.")
            }
            // A crowd at the server and a short limit are often over in a moment.
            let pause = seconds ?? (code >= 500 ? 1 : 60)
            return (words, pause <= 2 ? pause : nil)
        default: return (.failed("The answer of \(name) broke off. Try again."), 1)
        }
    }
}

/// Follows no redirect, because it could take the key and the picture to another server.
final class NoDetours: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
