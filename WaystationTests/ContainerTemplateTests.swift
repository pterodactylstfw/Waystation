import XCTest
@testable import Waystation

final class ContainerTemplateTests: XCTestCase {
    func testAssembleFillsTemplateAndClearsQuarantine() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let template = root.appendingPathComponent("Template")
        let source = root.appendingPathComponent("source")
        let output = root.appendingPathComponent("Out.app")
        let appexPath = "Contents/PlugIns/Extension.appex/Contents"

        try fm.createDirectory(at: template.appendingPathComponent(appexPath + "/Resources"), withIntermediateDirectories: true)
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: source.appendingPathComponent("manifest.json"))
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": "Keep"], format: .xml, options: 0)
        let templateInfo = template.appendingPathComponent("Contents/Info.plist")
        try plist.write(to: templateInfo)
        try plist.write(to: template.appendingPathComponent(appexPath + "/Info.plist"))
        XCTAssertEqual(setxattr(templateInfo.path, "com.apple.quarantine", "x", 1, 0, 0), 0)

        try ContainerTemplate.assemble(
            template: template, extensionFiles: source, name: "My Ext", version: "1.2.3", bundleID: "org.test.ext", output: output
        )

        func info(_ path: String) -> NSDictionary? { NSDictionary(contentsOf: output.appendingPathComponent(path)) }
        XCTAssertEqual(info("Contents/Info.plist")?["CFBundleIdentifier"] as? String, "org.test.ext")
        XCTAssertEqual(info("Contents/Info.plist")?["CFBundleExecutable"] as? String, "Keep")
        XCTAssertEqual(info(appexPath + "/Info.plist")?["CFBundleIdentifier"] as? String, "org.test.ext.Extension")
        XCTAssertEqual(info(appexPath + "/Info.plist")?["CFBundleShortVersionString"] as? String, "1.2.3")
        XCTAssertTrue(fm.fileExists(atPath: output.appendingPathComponent(appexPath + "/Resources/manifest.json").path))
        XCTAssertEqual(getxattr(output.appendingPathComponent("Contents/Info.plist").path, "com.apple.quarantine", nil, 0, 0, 0), -1)
    }

    /// Uses the template built into the app, so it also fails if a build forgets to include it.
    func testConvertedExtensionIsSignedAndUpdatesInPlace() async throws {
        let root = try makeTempDir(self)
        try writeFiles(["v1/manifest.json": manifest("1.0"), "v1/old.js": "", "v2/manifest.json": manifest("2.0")], in: root)
        let output = root.appendingPathComponent("Extensions")

        for version in ["v1", "v2"] {
            let package = try await ArchiveExtractor.shared.extract(sourceURL: root.appendingPathComponent(version))
            let project = try await ConverterService.shared.buildApp(package: package, in: output, identity: "-")
            XCTAssertEqual(project.containerAppURL.lastPathComponent, "MyExt.app")
            let check = await SigningManager.shared.verifySignature(for: project.containerAppURL)
            XCTAssertTrue(check.isValidOnDisk && check.isAdHoc, check.statusMessage)
        }

        let appex = output.appendingPathComponent("MyExt.app/Contents/PlugIns/Extension.appex/Contents")
        XCTAssertEqual(NSDictionary(contentsOf: appex.appendingPathComponent("Info.plist"))?["CFBundleShortVersionString"] as? String, "2.0")
        XCTAssertFalse(FileManager.default.fileExists(atPath: appex.appendingPathComponent("Resources/old.js").path))
    }

    private func manifest(_ version: String) -> String {
        #"{"manifest_version": 3, "name": "My Ext", "version": "\#(version)"}"#
    }
}
