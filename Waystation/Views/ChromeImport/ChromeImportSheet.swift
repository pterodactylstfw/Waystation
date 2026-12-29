import SwiftUI

/// Lists the extensions installed in Chrome, Brave, Edge and Arc and installs the chosen ones through the Store pipeline.
public struct ChromeImportSheet: View {
    let onInstall: ([ChromeInstalledExtension]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var found: [ChromeInstalledExtension]?
    @State private var installedIDs: Set<String> = []
    @State private var selected: Set<String> = []

    public init(onInstall: @escaping ([ChromeInstalledExtension]) -> Void) {
        self.onInstall = onInstall
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "square.and.arrow.down.on.square")
                    .font(.system(size: 28))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Import from Another Browser").font(.title2).fontWeight(.bold)
                    Text("Extensions found in Chrome, Brave, Edge and Arc are downloaded fresh from the Chrome Web Store and converted one by one.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if let found {
                if found.isEmpty {
                    ContentUnavailableView("No extensions found",
                                           systemImage: "puzzlepiece.extension",
                                           description: Text("Waystation looked in the Chrome, Brave, Edge and Arc profiles on this Mac."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(found) { ext in
                        row(ext)
                    }
                    .scrollContentBackground(.hidden)
                    .liquidGlass(cornerRadius: 12)
                }
            } else {
                ProgressView("Scanning browser profiles...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack(spacing: 12) {
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .glassButton()

                if let found, !found.isEmpty {
                    let installable = found.filter { !installedIDs.contains($0.id) && !$0.isEdgeOnly }.map(\.id)
                    Button(selected.count == installable.count ? "Select None" : "Select All") {
                        selected = selected.count == installable.count ? [] : Set(installable)
                    }
                    .glassButton()
                    .disabled(installable.isEmpty)
                }

                Spacer()

                Button {
                    onInstall((found ?? []).filter { selected.contains($0.id) })
                    dismiss()
                } label: {
                    Text(selected.isEmpty ? "Install" : "Install \(selected.count)").fontWeight(.semibold)
                }
                .glassButton(prominent: true)
                .keyboardShortcut(.defaultAction)
                .disabled(selected.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 560, height: 540)
        .task {
            let ids = Set(((try? await ExtensionRegistry.shared.loadAll()) ?? []).map(\.id))
            let scanned = await Task.detached { ChromeExtensionScanner.scan() }.value
            installedIDs = ids
            found = scanned
        }
    }

    private func row(_ ext: ChromeInstalledExtension) -> some View {
        let isInstalled = installedIDs.contains(ext.id)
        return Toggle(isOn: Binding(
            get: { selected.contains(ext.id) },
            set: { if $0 { selected.insert(ext.id) } else { selected.remove(ext.id) } }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(ext.name).fontWeight(.medium)
                    if isInstalled {
                        Text("In Library").font(.caption2).foregroundStyle(.green)
                    } else if ext.isEdgeOnly {
                        Text("From Edge Add-ons: look for it in the Store tab").font(.caption2).foregroundStyle(.secondary)
                    }
                    if let limitation = KnownLimitations.reason(for: ext.id) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .help(limitation)
                    } else if !ext.incompatibleAPIs.isEmpty {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .help("Uses APIs Safari doesn't support: \(ext.incompatibleAPIs.joined(separator: ", "))")
                    }
                }
                Text("v\(ext.version) · \(ext.profiles.joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.checkbox)
        .disabled(isInstalled || ext.isEdgeOnly)
    }
}
