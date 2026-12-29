import XCTest
@testable import Waystation

final class ProblemReportTests: XCTestCase {
    private let redactor = Redactor(homeDirectory: "/Users/janedoe", userName: "janedoe",
                                    fullName: "Jane-Ann Doering", computerName: "Jane's MacBook Pro")

    func testRedactorRemovesPersonalData() {
        let cases = [
            "[Signing] Detected signing identity: Apple Development: jane.d@example.com (AB12CD34EF)":
                "[Signing] Detected signing identity: Apple Development: <removed>",
            "[Signing] Signing 'A.app' with identity 'Apple Development: Jane O'Neil (AB12CD34EF)'...":
                "[Signing] Signing 'A.app' with identity 'Apple Development: <removed>'...",
            "[Signing] Signing 'A.app' with identity 'My Own Cert'...": "[Signing] Signing 'A.app' with identity '<removed>'...",
            "[Signing] Signing 'A.app' with identity '-'...": "[Signing] Signing 'A.app' with identity '-'...",
            "    DEVELOPMENT_TEAM = AB12CD34EF": "    DEVELOPMENT_TEAM = <removed>",
            "codesign --sign 0123456789ABCDEF0123456789abcdef01234567 --force": "codesign --sign <removed> --force",
            "Target location: /Users/janedoe/Library/Caches/org.waystation.app/converted":
                "Target location: ~/Library/Caches/org.waystation.app/converted",
            "Cannot open /Users/janedoe/Clients/Big Secret/ext.zip": "Cannot open ~/…/ext.zip",
            "Cannot open file:///Users/other/Library/x": "Cannot open file://~/Library/x",
            "/private/var/folders/ab/c1234/T/x.crx": "<temp>/T/x.crx",
            "copied /Volumes/Jane Backup/ext": "copied /Volumes/…/ext",
            "built by janedoe on Jane's MacBook Pro for JANE": "built by <user> on <user> for <user>",
            "missing icon_16x16@2x.png in Janet": "missing icon_16x16@2x.png in Janet",
        ]
        for (input, expected) in cases {
            XCTAssertEqual(redactor.redact(input), expected)
        }
    }

    func testLongLogKeepsNewestLinesAndStillFitsInTheAddress() throws {
        let log = (1...1000).map { "line \($0) 100% café & more + /Users/janedoe/x" }
        let report = ProblemReport(extensionName: "Dark Reader", extensionVersion: "4.9", extensionID: String(repeating: "a", count: 32),
                                   error: String(repeating: "é", count: 5000), log: log, environment: "Waystation 1", redactor: redactor)

        XCTAssertEqual(report.title, "Problem with Dark Reader 4.9")
        XCTAssertTrue(report.body.contains("line 1000 "))
        XCTAssertFalse(report.body.contains("line 1 "))
        XCTAssertFalse(report.body.contains("janedoe"))
        let url = try XCTUnwrap(ProblemReport.issueURL(title: report.title, body: report.body))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(items?.first { $0.name == "body" }?.value, report.body)
        XCTAssertNil(ProblemReport.issueURL(title: "", body: String(repeating: "a", count: 8000)))
    }
}
