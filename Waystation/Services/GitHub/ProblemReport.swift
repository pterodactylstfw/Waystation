import Foundation

/// A bug report for GitHub Issues. Issues are public, so logs and errors go through `Redactor` first and
/// the user edits the text before anything opens.
nonisolated public struct ProblemReport: Identifiable, Sendable {
    public let id = UUID()
    public let title: String
    public let body: String

    /// GitHub answers with an error page when the whole address is around 8,000 characters or more.
    static let maxURLLength = 7_400
    /// Leaves the user about 1,500 encoded characters of the address to describe the problem.
    static let maxPrefilledLength = 5_800

    init(
        extensionName: String?, extensionVersion: String?, extensionID: String?,
        error: String?, log: [String], environment: String, redactor: Redactor
    ) {
        let label = extensionName.map { String($0.prefix(100)) + (extensionVersion.map { " \($0)" } ?? "") }
        title = label.map { "Problem with \($0)" } ?? "Problem report"

        var details = "Extension: \(label ?? "(name or Chrome Web Store link)")\n"
        if let extensionID, extensionID.range(of: "^[a-p]{32}$", options: .regularExpression) != nil {
            details += "https://chromewebstore.google.com/detail/\(extensionID)\n"
        }
        details += environment + "\n"
        if let error { details += "Error: \(redactor.redact(error).prefix(500))\n" }

        let head = "**What happened**\n\n\n**What I expected**\n\n\n---\n\(details)"
        // Newest lines first, until the address is full. Lines are redacted before they are shortened,
        // so a cut never leaves half an email address behind.
        var lines: [String] = []
        var length = Self.encode(head).count + 100
        for line in log.reversed() {
            let clean = String(redactor.redact(line).prefix(300))
            length += Self.encode(clean + "\n").count
            guard length <= Self.maxPrefilledLength else { break }
            lines.insert(clean, at: 0)
        }
        body = lines.isEmpty ? head : head + "\nLog (last \(lines.count) lines):\n````\n" + lines.joined(separator: "\n") + "\n````\n"
    }

    /// The prefilled "new issue" page, or nil when the text is too long for GitHub to accept.
    static func issueURL(title: String, body: String) -> URL? {
        let address = ReleaseChecker.repositoryURL.absoluteString + "/issues/new?title=\(encode(title))&body=\(encode(body))"
        return address.count <= maxURLLength ? URL(string: address) : nil
    }

    private static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
    }

    /// Versions that matter for a bug report. Nothing here identifies the Mac or its user.
    @MainActor static var currentEnvironment: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let safari = Bundle(path: "/Applications/Safari.app")?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return "Waystation \(AppState.currentVersion) (\(build)), macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), Safari \(safari ?? "?")"
    }
}

/// Removes what could identify the user from a log line: signing identities, emails, paths, names.
nonisolated struct Redactor: Sendable {
    let homeDirectory: String
    /// Whole words to hide: account name, full name and its parts, computer name.
    let names: [String]

    init(homeDirectory: String, userName: String, fullName: String, computerName: String) {
        self.homeDirectory = homeDirectory
        let parts = fullName.components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 3 }
        // Longest first, so a full name goes before its parts.
        names = ([userName, fullName, computerName] + parts).filter { !$0.isEmpty }.sorted { $0.count > $1.count }
    }

    static var current: Redactor {
        Redactor(homeDirectory: NSHomeDirectory(), userName: NSUserName(), fullName: NSFullUserName(),
                 computerName: Host.current().localizedName ?? "")
    }

    func redact(_ text: String) -> String {
        var result = text
        func replace(_ pattern: String, _ replacement: String) {
            result = result.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        // Signing: the certificate name holds an email or a full name, the rest identifies the Apple account.
        replace(#"(?i)(Apple Development|Apple Distribution|Mac Developer|iPhone Developer|Developer ID Application|3rd Party Mac Developer Application): [^\n]*?\([A-Z0-9]{10}\)"#, "$1: <removed>")
        replace(#"(?i)(signing identity: )(?!Apple Development: <removed>)[^\n]+"#, "$1<removed>")
        replace(#"(?i)(with identity ')(?!-'|Apple Development: <removed>)[^\n]+'"#, "$1<removed>'")
        replace(#"(?i)((?:DEVELOPMENT_TEAM|TeamIdentifier|CODE_SIGN_IDENTITY)\s*=\s*)(?!-)[^\n]+"#, "$1<removed>")
        replace(#"\b[0-9A-Fa-f]{40}\b"#, "<removed>")
        // Not icon@2x.png.
        replace(#"(?i)[A-Z0-9._%+-]+@(?![0-9]x\b)[A-Z0-9-]+(\.[A-Z0-9-]+)+"#, "<email>")

        // Paths: folders outside ~/Library are the user's own, so only the last part is kept.
        result = result.replacingOccurrences(of: homeDirectory, with: "~")
        replace(#"/Users/[^/\s'"]+"#, "~")
        replace(#"~/(?!Library/)[^\n'"]*/"#, "~/…/")
        replace(#"(/private)?/var/folders/[^/\s]+/[^/\s]+"#, "<temp>")
        replace(#"/Volumes/[^/\n'"]+"#, "/Volumes/…")

        for name in names {
            replace("(?i)(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: name) + "(?![\\p{L}\\p{N}])", "<user>")
        }
        return result
    }
}
