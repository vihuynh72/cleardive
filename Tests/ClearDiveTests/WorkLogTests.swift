import DiveCore
import Foundation
import Testing
@testable import ClearDive

@Suite struct WorkLogTests {
    @Test func addsOneLineForEachStep() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = WorkLog(folder: folder)
        log.write(.doing("Clicking Send", careful: true), for: "send it")
        log.write(.finished("Sent"), for: "send it")
        let file = try #require(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0].contains("Clicking Send") && lines[1].contains("Sent"))
        #expect(lines[0].contains(#/T\d\d:\d\d:\d\d\.\d{3}Z/#))
        let access = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(access == 0o600)
    }
}
