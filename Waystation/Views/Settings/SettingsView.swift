import SwiftUI

/// Settings and preferences window for Waystation.
/// Conforms to macOS Human Interface Guidelines and AD-1.
public struct SettingsView: View {
    @Bindable private var settings = AppSettings.shared
    private let appState: AppState

    /// nil while detecting, "-" when there is no certificate.
    @State private var signingIdentity: String?
    @State private var isAgentActive = false
    @State private var isAccessibilityGranted = false
    @State private var showSafariHelp = false
    @State private var extensionsSize: Int64?
    @State private var cacheSize: Int64?
    @State private var cacheError: String?
    @State private var problemReport: ProblemReport?

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }
            updatesTab
                .tabItem { Label("Updates", systemImage: "arrow.triangle.2.circlepath") }
            safariTab
                .tabItem { Label("Safari", systemImage: "safari") }
            signingTab
                .tabItem { Label("Signing", systemImage: "signature") }
            storageTab
                .tabItem { Label("Storage", systemImage: "internaldrive") }
            aboutTab
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 400)
        .task {
            isAccessibilityGranted = SafariAutomationService.shared.isAccessibilityGranted()
            isAgentActive = await LaunchdManager.shared.isAgentInstalled
            signingIdentity = await SigningManager.shared.detectSigningIdentity()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The permission is granted in System Settings, so read it again when the user comes back.
            isAccessibilityGranted = SafariAutomationService.shared.isAccessibilityGranted()
        }
        .onChange(of: settings.autoResignEnabled) { refreshAgentStatus() }
        .onChange(of: settings.autoResignIntervalDays) { refreshAgentStatus() }
        .sheet(isPresented: $showSafariHelp) { HelpGuideView(section: .persistence) }
        .sheet(item: $problemReport) { ProblemReportSheet(report: $0) }
    }

    private func refreshAgentStatus() {
        Task {
            // AppSettings waits 200 ms before it changes the agent.
            try? await Task.sleep(for: .seconds(1))
            isAgentActive = await LaunchdManager.shared.isAgentInstalled
        }
    }

    // MARK: - General Tab
    private var generalTab: some View {
        Form {
            Section {
                Picker("Appearance", selection: $settings.theme) {
                    ForEach(AppTheme.allCases) { theme in
                        Text(theme.rawValue).tag(theme)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                Toggle("Open an extension's app after installing it", isOn: $settings.autoOpenSafariOnInstall)
            } footer: {
                footer("Opening the app once helps Safari notice the new extension.")
            }
        }
    }

    // MARK: - Updates Tab
    private var updatesTab: some View {
        Form {
            Section {
                Toggle("Update extensions automatically", isOn: $settings.autoUpdateExtensions)
                checkRow(
                    lastCheck: settings.lastExtensionCheck,
                    status: extensionUpdateStatus,
                    isChecking: appState.isCheckingExtensions
                ) { await appState.checkExtensions() }
            } header: {
                Text("Extensions")
            } footer: {
                footer("Checks the Chrome Web Store every 6 hours, also while Waystation is closed, and installs newer versions.")
            }

            Section("Waystation") {
                Toggle("Tell me when a new version is out", isOn: $settings.notifyNewVersions)
                checkRow(
                    lastCheck: settings.lastReleaseCheck,
                    status: releaseStatus,
                    isChecking: appState.isCheckingRelease
                ) { await appState.checkForNewVersion() }
                if appState.latestWaystationVersion != nil {
                    Link("Download the new version", destination: ReleaseChecker.downloadURL)
                }
            }
        }
    }

    private var extensionUpdateStatus: String? {
        let failed = appState.libraryViewModel.failedUpdateChecks
        let available = appState.libraryViewModel.availableUpdates.count
        if failed > 0 { return "Could not check \(failed) extension\(failed == 1 ? "" : "s"). The log has the details." }
        if available > 0 { return "\(available) update\(available == 1 ? "" : "s") available in the Library." }
        return nil
    }

    private var releaseStatus: String? {
        if let error = appState.releaseCheckError { return "Could not check: \(error)" }
        if let version = appState.latestWaystationVersion {
            return "Waystation \(version) is available. You have \(AppState.currentVersion)."
        }
        return nil
    }

    private func checkRow(
        lastCheck: Date?, status: String?, isChecking: Bool, check: @escaping () async -> Void
    ) -> some View {
        LabeledContent {
            HStack {
                if isChecking { ProgressView().controlSize(.small) }
                Button("Check Now") { Task { await check() } }
                    .disabled(isChecking)
            }
        } label: {
            Text("Last checked: \(lastCheck?.formatted(date: .abbreviated, time: .shortened) ?? "never")")
            if let status { Text(status) }
        }
    }

    // MARK: - Safari Tab
    private var safariTab: some View {
        Form {
            Section {
                Toggle("Turn on “Allow unsigned extensions” for me (experimental)", isOn: $settings.autoToggleSafariDevelopOption)
                LabeledContent("Accessibility permission") {
                    if isAccessibilityGranted {
                        statusLabel("Granted", systemImage: "checkmark.circle.fill", color: .green)
                    } else {
                        Button("Grant Permission…") { SafariAutomationService.shared.requestAccessibilityPermission() }
                    }
                }
                Button("Launch Safari & Prepare Extensions") {
                    Task {
                        await SafariAutomationService.shared.launchSafariAndPrepare(
                            autoToggleDevelopOption: settings.autoToggleSafariDevelopOption
                        )
                    }
                }
            } footer: {
                footer("The option above works when you launch Safari with this button. It needs the Accessibility permission.")
            }

            Section {
                Button("Open Safari Developer Settings") {
                    if isAccessibilityGranted {
                        Task { await SafariAutomationService.shared.openSafariDeveloperSettings() }
                    } else {
                        SafariAutomationService.shared.requestAccessibilityPermission()
                    }
                }
                Button("Why Extensions Turn Off When Safari Quits…") { showSafariHelp = true }
            }
        }
    }

    // MARK: - Signing Tab
    private var signingTab: some View {
        Form {
            Section {
                LabeledContent("Certificate") {
                    switch signingIdentity {
                    case nil:
                        Text("Checking…")
                    case "-":
                        Text("None")
                    case let identity?:
                        statusLabel(identity, systemImage: "checkmark.seal.fill", color: .green)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(identity)
                    }
                }
            } footer: {
                switch signingIdentity {
                case nil:
                    EmptyView()
                case "-":
                    footer("You don't need one. Waystation signs extensions on this Mac without a certificate (ad-hoc), and that signature does not expire.")
                default:
                    footer("Waystation signs extensions on this Mac with this certificate.")
                }
            }

            Section {
                Toggle("Keep extensions signed in the background", isOn: $settings.autoResignEnabled)
                if settings.autoResignEnabled {
                    Picker("Sign again every", selection: $settings.autoResignIntervalDays) {
                        Text("3 days").tag(3)
                        Text("5 days (recommended)").tag(5)
                        Text("6 days").tag(6)
                    }
                    LabeledContent("Background task") {
                        if isAgentActive {
                            statusLabel("On", systemImage: "checkmark.circle.fill", color: .green)
                        } else {
                            statusLabel("Not installed", systemImage: "exclamationmark.triangle.fill", color: .orange)
                        }
                    }
                }
            } footer: {
                footer("A safety net: Waystation signs every extension again and checks the result, also while it is closed.")
            }
        }
    }

    // MARK: - Storage Tab
    private var storageTab: some View {
        Form {
            Section {
                LabeledContent("Installed extensions", value: sizeText(extensionsSize))
            }

            Section {
                LabeledContent("Cache", value: sizeText(cacheSize))
                Button("Clean Cache") { Task { await cleanCache() } }
                    .disabled(cacheSize ?? 0 == 0 || appState.dropZoneViewModel.isBusy || appState.isCheckingExtensions)
                if let cacheError {
                    Text(cacheError).foregroundStyle(.red)
                }
            } footer: {
                footer("Downloads and temporary files left over from installs. Installed extensions don't need them. Files from the last hour stay, in case an install is still using them.")
            }
        }
        .task { await measureStorage() }
    }

    private func sizeText(_ size: Int64?) -> String {
        size?.formatted(.byteCount(style: .file)) ?? "Calculating…"
    }

    private func measureStorage() async {
        let extensions = await ExtensionRegistry.shared.extensionsDirectory
        (extensionsSize, cacheSize) = await Task.detached {
            (LibraryViewModel.diskUsage(of: [extensions]), LibraryViewModel.diskUsage(of: LibraryViewModel.stagingFolders()))
        }.value
    }

    private func cleanCache() async {
        do {
            // Without the list of installed extensions there is no telling what they use, so nothing is removed.
            let keep = try await ExtensionRegistry.shared.loadAll().map(\.containerAppPath)
            await Task.detached { LibraryViewModel.purgeStagingCaches(keeping: keep) }.value
            cacheError = nil
        } catch {
            cacheError = "Nothing was cleaned. Could not read the list of installed extensions: \(error.localizedDescription)"
        }
        await measureStorage()
    }

    // MARK: - About Tab
    private var aboutTab: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Waystation").font(.title2.bold())
                        Text("Version \(AppState.currentVersion)")
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }

            Section {
                Link("Waystation on GitHub", destination: ReleaseChecker.repositoryURL)
                Link("Which Extensions Work", destination: ReleaseChecker.compatibilityURL)
                Button("Report a Problem…") { problemReport = appState.makeProblemReport() }
            }
        }
    }

    // MARK: - Helpers
    private func footer(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statusLabel(_ text: String, systemImage: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage).foregroundStyle(color)
            Text(text)
        }
    }
}
