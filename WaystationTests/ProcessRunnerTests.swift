import XCTest
@testable import Waystation

@MainActor
final class ProcessRunnerTests: XCTestCase {
    /// waitUntilExit() hung about once in a few hundred short commands, so run many.
    func testManyShortCommandsAllFinish() async throws {
        try await withThrowingTaskGroup(of: Int32.self) { group in
            for i in 0..<200 {
                group.addTask {
                    try await ProcessRunner().run(command: "/bin/sh", arguments: ["-c", "echo hi; exit \(i % 3)"]).exitCode
                }
            }
            var codes: [Int32: Int] = [:]
            for try await code in group { codes[code, default: 0] += 1 }
            XCTAssertEqual(codes, [0: 67, 1: 67, 2: 66])
        }
    }

    func testCollectsBothStreams() async throws {
        let result = try await ProcessRunner().run(command: "/bin/sh", arguments: ["-c", "echo out; echo err >&2"])
        XCTAssertEqual(result.standardOutput, "out")
        XCTAssertEqual(result.standardError, "err")
    }
}
