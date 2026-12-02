import XCTest
@testable import Waystation

@MainActor
final class XcodeProjectPatcherTests: XCTestCase {
    // Trimmed-down excerpt in the shape safari-web-extension-converter generates.
    // GUESS: real converter output may differ (e.g. a deployment target other than 10.14).
    private let pbxproj = """
    \t\tA1 /* Debug */ = {
    \t\t\tbuildSettings = {
    \t\t\t\tMACOSX_DEPLOYMENT_TARGET = 10.14;
    \t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "org.waystation.ext.Control-Panel-for-YouTube";
    \t\t\t};
    \t\t};
    \t\tA2 /* Debug */ = {
    \t\t\tbuildSettings = {
    \t\t\t\tMACOSX_DEPLOYMENT_TARGET = 10.14;
    \t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = org.waystation.ext.controlpanelforyoutube.Extension;
    \t\t\t};
    \t\t};
    """

    private let bundleID = "org.waystation.ext.controlpanelforyoutube"

    func testRaisesDeploymentTarget() {
        let out = ConverterService.patchedPBXProj(pbxproj, bundleID: bundleID)
        XCTAssertFalse(out.contains("10.14"))
        XCTAssertEqual(out.components(separatedBy: "MACOSX_DEPLOYMENT_TARGET = 14.0;").count - 1, 2)
    }

    func testAlignsAppAndExtensionBundleIDs() {
        let out = ConverterService.patchedPBXProj(pbxproj, bundleID: bundleID)
        XCTAssertTrue(out.contains("PRODUCT_BUNDLE_IDENTIFIER = \(bundleID);"))
        XCTAssertTrue(out.contains("PRODUCT_BUNDLE_IDENTIFIER = \(bundleID).Extension;"))
        XCTAssertFalse(out.contains("Control-Panel-for-YouTube"))
    }

    func testIsIdempotent() {
        let once = ConverterService.patchedPBXProj(pbxproj, bundleID: bundleID)
        XCTAssertEqual(ConverterService.patchedPBXProj(once, bundleID: bundleID), once)
    }

    func testLeavesOtherLinesAlone() {
        let input = "\t\t\t\tSWIFT_VERSION = 5.0;\n\t\t\t\tINFOPLIST_FILE = Info.plist;"
        XCTAssertEqual(ConverterService.patchedPBXProj(input, bundleID: bundleID), input)
    }

    func testPatchesNewXcprojFormat() {
        let xcproj = """
            "MACOSX_DEPLOYMENT_TARGET": "27.2",
            "PRODUCT_BUNDLE_IDENTIFIER": "org.waystation.ext.ControlPanelforYouTube",
            "PRODUCT_BUNDLE_IDENTIFIER": "org.waystation.ext.controlpanelforyoutube.Extension",
        """
        let out = ConverterService.patchedPBXProj(xcproj, bundleID: bundleID)
        XCTAssertTrue(out.contains("\"MACOSX_DEPLOYMENT_TARGET\": \"14.0\","))
        XCTAssertTrue(out.contains("\"PRODUCT_BUNDLE_IDENTIFIER\": \"\(bundleID)\","))
        XCTAssertTrue(out.contains("\"PRODUCT_BUNDLE_IDENTIFIER\": \"\(bundleID).Extension\","))
        XCTAssertFalse(out.contains("ControlPanelforYouTube\""))
    }
}
