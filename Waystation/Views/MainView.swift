import SwiftUI

/// Main container view coordinating the 3-tab layout, Doctor environment banner, and live log drawer.
/// Conforms to AD-1 and integrates Story 1.1, Story 1.4, Story 2.1, and Story 3.1.
public struct MainView: View {
    @State private var appState = AppState()
    @State private var showChromeImport = false

    public init() {}

    public var body: some View {
        ZStack {
            LiquidAmbientBackground()

            VStack(spacing: 0) {
                DoctorBannerView(appState: appState)
                ReleaseBannerView(appState: appState)

                TabView(selection: $appState.selectedTab) {
                    StoreView(viewModel: appState.storeViewModel)
                        .tabItem {
                            Label(AppTab.store.rawValue, systemImage: AppTab.store.iconName)
                        }
                        .tag(AppTab.store)

                    DropZoneView(
                        viewModel: appState.dropZoneViewModel,
                        onGoToLibrary: {
                            appState.selectedTab = .library
                        }
                    )
                        .tabItem {
                            Label(AppTab.dropZone.rawValue, systemImage: AppTab.dropZone.iconName)
                        }
                        .tag(AppTab.dropZone)

                    LibraryView(
                        viewModel: appState.libraryViewModel,
                        onExploreStore: {
                            appState.selectedTab = .store
                        }
                    )
                    .tabItem {
                        Label(AppTab.library.rawValue, systemImage: AppTab.library.iconName)
                    }
                    .tag(AppTab.library)
                }

                // Live Log Drawer pinned to bottom (Story 1.4 / AD-1)
                LogDrawerView(viewModel: appState.logDrawerViewModel)
            }
        }
        .frame(minWidth: 900, minHeight: 620)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    showChromeImport = true
                } label: {
                    Label("Import from Another Browser", systemImage: "square.and.arrow.down.on.square")
                }
                .help("Install the extensions you already use in Chrome, Brave, Edge or Arc")
            }
            ToolbarItem(placement: .automatic) {
                Button {
                    appState.showHelpGuide = true
                } label: {
                    Label("Help & Guide", systemImage: "questionmark.circle")
                }
                .help("Open Safari Setup & Persistence Guide (⌘/)")
            }
            ToolbarItem(placement: .automatic) {
                Button {
                    appState.reportProblem()
                } label: {
                    Label("Report a Problem", systemImage: "exclamationmark.bubble")
                }
                .help("Report a problem on GitHub")
            }
        }
        .sheet(isPresented: $appState.showHelpGuide) {
            HelpGuideView()
        }
        .sheet(isPresented: $appState.showFirstSteps) {
            FirstStepsView(
                onOpenStore: { appState.selectedTab = .store },
                onImport: { showChromeImport = true }
            )
        }
        .sheet(item: $appState.problemReport) { report in
            ProblemReportSheet(report: report)
        }
        .sheet(isPresented: $showChromeImport) {
            ChromeImportSheet { picked in
                Task { await appState.installFromChrome(picked) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .reSignAllRequested)) { _ in
            // ⌘R goes through the Library view model so the list, badges and log drawer update.
            Task { await appState.libraryViewModel.reSignAll() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .showHelpGuide)) { _ in
            appState.showHelpGuide = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .showFirstSteps)) { _ in
            appState.showFirstSteps = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .reportProblem)) { note in
            appState.reportProblem(about: note.object as? InstalledExtension)
        }
        .task {
            await appState.showFirstStepsIfNew()
        }
        .task {
            // Verify developer environment when launching the app
            await appState.checkEnvironment()
        }
        .task {
            await appState.runAutoUpdateLoop()
        }
        .task {
            await appState.runReleaseCheckLoop()
        }
    }
}
