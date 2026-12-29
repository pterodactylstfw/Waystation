import SwiftUI

/// Banner shown when GitHub has a newer Waystation release than the one running.
public struct ReleaseBannerView: View {
    @Bindable var appState: AppState

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        if let version = appState.newWaystationVersion {
            HStack(spacing: 14) {
                Image(systemName: "arrow.down.app.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.tint)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Waystation \(version) is available")
                        .font(.headline)
                    Text("You have \(AppState.currentVersion). Your extensions stay installed when you replace the app.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Download") { NSWorkspace.shared.open(ReleaseChecker.downloadURL) }
                    .glassButton(prominent: true)

                Button {
                    withAnimation { appState.dismissNewVersion() }
                } label: {
                    Label("Skip This Version", systemImage: "xmark").labelStyle(.iconOnly)
                }
                .glassButton()
                .help("Hide until the next version")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .liquidGlass(cornerRadius: 14, intensity: .prominent, tintColor: .accentColor)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
