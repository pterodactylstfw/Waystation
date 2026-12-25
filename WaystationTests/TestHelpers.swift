import Foundation
import XCTest

/// Creates a fresh temp directory and removes it when the test ends.
func makeTempDir(_ test: XCTestCase) throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("WaystationTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    test.addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    return dir
}

/// Writes `files` (relative path -> contents) under `root`, creating folders as needed.
func writeFiles(_ files: [String: String], in root: URL) throws {
    for (path, contents) in files {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// Zips `source` with ditto. `keepParent` wraps everything in a top folder, like Finder > Compress.
func zip(_ source: URL, to zipURL: URL, keepParent: Bool = false) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    process.arguments = ["-c", "-k"] + (keepParent ? ["--keepParent"] : []) + [source.path, zipURL.path]
    // Not waitUntilExit(), which can hang: see ProcessRunner.
    let exited = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }
    try process.run()
    exited.wait()
    XCTAssertEqual(process.terminationStatus, 0, "ditto failed to create the test zip")
}

func le32(_ value: UInt32) -> Data {
    withUnsafeBytes(of: value.littleEndian) { Data($0) }
}

let crxMagic = Data("Cr24".utf8)
