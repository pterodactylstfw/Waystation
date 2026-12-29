import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        setupIcons()
    }

    func setupIcons() {
        let icon = NSImage(named: "AppIcon")
            ?? Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) }

        if let icon = icon {
            NSApplication.shared.applicationIconImage = icon
            for window in NSApplication.shared.windows {
                window.miniwindowImage = icon
            }
        }
    }
}

/// Process entry point. The launchd agents run the binary with `--headless-resign` or `--headless-update`; those must not
/// start SwiftUI, open a window or show a Dock icon, so they are handled here before `MyApp.main()`.
@main
enum WaystationMain {
    @MainActor
    static func main() {
        // As the XCTest host, run a bare AppKit loop: the full app would open a window, rewrite the
        // launchd agent to point at the test build and run Safari/Doctor checks while tests run.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            NSApplication.shared.setActivationPolicy(.prohibited)
            NSApplication.shared.run()
            return
        }
        if CommandLine.arguments.contains("--headless-update") {
            runBackgroundUpdate()
        }
        guard CommandLine.arguments.contains("--headless-resign") else {
            MyApp.main()
            return
        }
        Task {
            print("[Waystation Daemon] Starting background re-sign at \(Date())")
            do {
                let report = try await SigningManager.shared.reSignAll(onOutputLine: { print($0) })
                for failure in report.failed {
                    print("[Waystation Daemon] FAILED \(failure.name): \(failure.reason)")
                }
                exit(report.failed.isEmpty ? 0 : 1)
            } catch {
                print("[Waystation Daemon] Could not read the extension registry: \(error.localizedDescription)")
                exit(1)
            }
        }
        dispatchMain()
    }

    @MainActor
    private static func runBackgroundUpdate() -> Never {
        guard AppSettings.shared.autoUpdateExtensions else { exit(0) }
        // A hung codesign would otherwise hold the extension lock and block the app.
        DispatchQueue.global().asyncAfter(deadline: .now() + 3600) {
            print("[Updates] Stopped: the run took more than an hour.")
            exit(1)
        }
        Task {
            print("[Updates] Background check at \(Date())")
            do {
                // Each update leaves its unpacked sources behind; the app may stay closed for months.
                let keep = try await ExtensionRegistry.shared.loadAll().map(\.containerAppPath)
                LibraryViewModel.purgeStagingCaches(keeping: keep)
                exit(try await BackgroundUpdater.run { print($0) } ? 0 : 1)
            } catch {
                print("[Updates] Background check failed: \(error.localizedDescription)")
                exit(1)
            }
        }
        dispatchMain()
    }
}

struct MyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var settings = AppSettings.shared
    /// Owned here because the Settings window needs it too.
    @State private var appState = AppState()

    init() {
        if let icon = NSImage(named: "AppIcon")
            ?? Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap({ NSImage(contentsOf: $0) }) {
            NSApplication.shared.applicationIconImage = icon
        }
    }

    var body: some Scene {
        WindowGroup {
            MainView(appState: appState)
                .preferredColorScheme(settings.theme.colorScheme)
                .task {
                    // Keep the background launch agents' path synced if app was moved or settings enabled
                    await AppSettings.shared.updateLaunchdAgent()
                }
                .task {
                    // Ensure window miniwindow icons match AppIcon smoothly without blocking main thread
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    if let icon = NSApplication.shared.applicationIconImage {
                        for window in NSApplication.shared.windows {
                            window.miniwindowImage = icon
                        }
                    }
                }
        }
        .windowStyle(.automatic)
        .defaultSize(width: 1050, height: 720)
        .commands {
            // Each window would have its own state and its own auto-update loop over the same extensions.
            CommandGroup(replacing: .newItem) {}

            CommandMenu("Extensions") {
                Button("Re-sign All Extensions") {
                    NotificationCenter.default.post(name: .reSignAllRequested, object: nil)
                }
                .keyboardShortcut("r", modifiers: [.command])
            }

            CommandGroup(replacing: .help) {
                Button("Waystation Guide & Setup") {
                    NotificationCenter.default.post(name: .showHelpGuide, object: nil)
                }
                .keyboardShortcut("/", modifiers: [.command])

                Button("First Steps") {
                    NotificationCenter.default.post(name: .showFirstSteps, object: nil)
                }

                Button("Report a Problem…") {
                    NotificationCenter.default.post(name: .reportProblem, object: nil)
                }
            }
        }

        Settings {
            SettingsView(appState: appState)
                .preferredColorScheme(settings.theme.colorScheme)
        }
    }
}
