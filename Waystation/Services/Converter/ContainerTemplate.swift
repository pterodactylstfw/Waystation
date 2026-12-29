import Foundation

/// Builds an extension's container app from the precompiled template, without Xcode.
/// The result is unsigned: sign it with `SigningManager` before use.
nonisolated enum ContainerTemplate {
    static func assemble(
        template: URL, extensionFiles: URL, name: String, version: String, bundleID: String, output: URL
    ) throws {
        let fm = FileManager.default
        try fm.copyItem(at: template, to: output)
        let appex = output.appendingPathComponent("Contents/PlugIns/Extension.appex")

        let resources = appex.appendingPathComponent("Contents/Resources")
        try? fm.removeItem(at: resources)
        try fm.copyItem(at: extensionFiles, to: resources)

        try setInfo(of: output, name: name, version: version, bundleID: bundleID)
        try setInfo(of: appex, name: name, version: version, bundleID: bundleID + ".Extension")

        // A downloaded Waystation is quarantined, and copies inherit that: macOS would then refuse to open the app.
        // Finder info must go too, because codesign rejects it.
        let files = [output] + (fm.enumerator(at: output, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
        for file in files {
            for attribute in ["com.apple.quarantine", "com.apple.FinderInfo", "com.apple.ResourceFork"] {
                removexattr(file.path, attribute, XATTR_NOFOLLOW)
            }
        }
    }

    private static func setInfo(of bundle: URL, name: String, version: String, bundleID: String) throws {
        let url = bundle.appendingPathComponent("Contents/Info.plist")
        guard var info = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        info["CFBundleIdentifier"] = bundleID
        info["CFBundleName"] = name
        info["CFBundleDisplayName"] = name
        info["CFBundleShortVersionString"] = version
        info["CFBundleVersion"] = version
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url)
    }
}
