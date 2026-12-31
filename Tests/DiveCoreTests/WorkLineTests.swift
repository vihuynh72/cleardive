import Foundation
import Testing
@testable import DiveCore

/// The lines are from real sessions of Claude Code 2.1.358, cut to what matters.
@Suite struct WorkLineTests {
    private func read(_ line: String) -> WorkLine? { WorkLine(Data(line.utf8)) }

    @Test func knowsASessionThatIsFencedIn() {
        func start(_ mode: String = "dontAsk", fence: Bool = true, servers: String = "", key: String = "none") -> WorkLine? {
            read(#"{"type":"system","subtype":"init","permissionMode":"\#(mode)","sandbox_enabled":\#(fence),"mcp_servers":[\#(servers)],"apiKeySource":"\#(key)"}"#)
        }
        #expect(start() == .began(wrong: nil))
        for line in [start("default"), start(fence: false), start(servers: #"{"name":"mail"}"#), start(key: "ANTHROPIC_API_KEY"),
                     read(#"{"type":"system","subtype":"init"}"#)] {
            guard case .began(let wrong?) = line else { Issue.record("taken for good"); continue }
            #expect(!wrong.isEmpty)
        }
    }

    @Test func saysWhatItDoes() {
        #expect(read(#"{"type":"assistant","message":{"content":[{"type":"text","text":"I'll run it."}]}}"#) == nil)
        #expect(read(#"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"npm test\necho $?"}}]}}"#)
            == .doing("Run npm test"))
        #expect(read(#"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"./check.sh","description":"Run check.sh after the fix"}}]}}"#)
            == .doing("Run check.sh after the fix"))
        #expect(read(#"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"/work/copy/calc.py"}}]}}"#)
            == .doing("Edit calc.py"))
        #expect(read(#"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/work/copy/calc.py"}}]}}"#) == nil)
    }

    @Test func knowsHowMuchOfThePlanIsUsed() {
        let end = Date(timeIntervalSince1970: 1798862400)
        func limit(_ status: String, overage: Bool = false) -> WorkLine? {
            read(#"{"type":"rate_limit_event","rate_limit_info":{"status":"\#(status)","resetsAt":1798862400,"isUsingOverage":\#(overage),"unifiedWindows":{"five_hour":{"utilization":0.2,"resetsAt":1798800000},"seven_day":{"utilization":0.41,"resetsAt":1798862400}}}}"#)
        }
        #expect(limit("allowed") == .used(0.41, until: end))
        #expect(limit("rejected") == .usedUp(until: end))
        // From here on every answer would cost money.
        #expect(limit("allowed", overage: true) == .usedUp(until: end))
    }

    @Test func readsAReport() {
        let line = read(#"{"type":"result","subtype":"success","is_error":false,"result":"{}","structured_output":{"did":"Fixed add().","state":"done","next":""}}"#)
        guard case .ended(let answer) = line else { Issue.record("no answer"); return }
        #expect(answer.read(WorkReport.self) == WorkReport(did: "Fixed add().", state: .done) && answer.trouble == nil)
        #expect(read(#"{"type":"result","subtype":"success","is_error":false,"result":"hello"}"#) == .ended(WorkAnswer(trouble: "no report")))
    }

    /// An order that failed can call itself a success.
    @Test func aBrokenOrderIsNoReport() {
        #expect(read(#"{"type":"result","subtype":"success","is_error":true,"terminal_reason":"api_error","api_error_status":404,"result":"There's an issue with the selected model."}"#)
            == .ended(WorkAnswer(trouble: "There's an issue with the selected model.")))
        #expect(read(#"{"type":"result","subtype":"error_max_turns","is_error":true,"terminal_reason":"max_turns"}"#)
            == .ended(WorkAnswer(trouble: "max turns")))
    }

    @Test func leavesOutTheRest() {
        for line in ["", "half a line {", #"{"type":"user","message":{"content":"x"}}"#, #"{"type":"system","subtype":"thinking_tokens"}"#, "[]"] {
            #expect(read(line) == nil, "\(line)")
        }
        #expect((try? JSONSerialization.jsonObject(with: Data(WorkReport.schema.utf8))) != nil)
    }
}
