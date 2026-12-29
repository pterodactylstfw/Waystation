import XCTest
@testable import Waystation

final class ReleaseCheckerTests: XCTestCase {
    func testOnlyNewerVersionsAreReported() {
        XCTAssertEqual(ReleaseChecker.newerVersion(tag: "v1.3.2", than: "1.3.1"), "1.3.2")
        XCTAssertEqual(ReleaseChecker.newerVersion(tag: "v1.10.0", than: "1.9.9"), "1.10.0")
        XCTAssertNil(ReleaseChecker.newerVersion(tag: "v1.3.1", than: "1.3.1"))
        XCTAssertNil(ReleaseChecker.newerVersion(tag: "v1.3.1", than: "1.4.0"))
        XCTAssertNil(ReleaseChecker.newerVersion(tag: "nightly", than: "1.3.1"))
    }
}
