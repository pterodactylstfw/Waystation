import SwiftUI

/// Card view representing a single installed Safari extension in the Library.
/// Conforms to Story 3.1, Story 3.2, Story 3.3, and macOS 26/27 Liquid Glass design principles.
public struct ExtensionRowView: View {
    public let ext: InstalledExtension
    public let signatureStatus: SignatureVerificationResult?
    public let onReveal: () -> Void
    public let onUninstall: () -> Void
    public let updateVersion: String?
    public let isUpdating: Bool
    public let onUpdate: () -> Void

    @State private var isHovered: Bool = false

    public init(
        ext: InstalledExtension,
        signatureStatus: SignatureVerificationResult? = nil,
        onReveal: @escaping () -> Void,
        onUninstall: @escaping () -> Void,
        updateVersion: String? = nil,
        isUpdating: Bool = false,
        onUpdate: @escaping () -> Void = {}
    ) {
        self.updateVersion = updateVersion
        self.isUpdating = isUpdating
        self.onUpdate = onUpdate
        self.ext = ext
        self.signatureStatus = signatureStatus
        self.onReveal = onReveal
        self.onUninstall = onUninstall
    }

    private var formattedDate: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: ext.installedDate)
    }

    public var body: some View {
        HStack(spacing: 16) {
            // Extension Icon Container with Liquid Glass Sheen
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.blue.opacity(0.2), Color.purple.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 52, height: 52)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.3), Color.white.opacity(0.05)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
                    .shadow(color: Color.blue.opacity(0.15), radius: 6, x: 0, y: 2)

                if let data = ext.iconData, let nsImage = NSImage(data: data) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    Image(systemName: "puzzlepiece.extension.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(Color.accentColor)
                }
            }

            // Extension Info
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(ext.name)
                        .font(.headline)
                        .fontWeight(.semibold)

                    Text("v\(ext.version)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.1))
                        .clipShape(Capsule())
                }

                Text(ext.bundleIdentifier)
                    .font(.caption)
                    .fontDesign(.monospaced)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    Label(formattedDate, systemImage: "calendar")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    // Badge reflects what `codesign --verify` reports right now, not a date-based guess.
                    HStack(spacing: 5) {
                        Circle()
                            .fill(signatureBadge.color)
                            .frame(width: 6, height: 6)
                            .shadow(color: signatureBadge.color.opacity(0.5), radius: 2)

                        Text(signatureBadge.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(signatureBadge.color)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(signatureBadge.color.opacity(0.12))
                    .clipShape(Capsule())
                    .help(signatureStatus?.statusMessage ?? "Checking signature…")

                    Label("Signed \(ext.lastSignedDate.formatted(.relative(presentation: .named)))", systemImage: "signature")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.top, 2)
            }

            Spacer()

            // Actions
            HStack(spacing: 8) {
                if let updateVersion {
                    Button {
                        onUpdate()
                    } label: {
                        if isUpdating {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Update to v\(updateVersion)", systemImage: "arrow.down.circle")
                        }
                    }
                    .glassButton(prominent: true)
                    .controlSize(.large)
                    .disabled(isUpdating)
                    .help("Download v\(updateVersion) from the Chrome Web Store and reinstall")
                }

                Button {
                    NotificationCenter.default.post(name: .reportProblem, object: ext)
                } label: {
                    Label("Report a Problem", systemImage: "exclamationmark.bubble").labelStyle(.iconOnly)
                }
                .glassButton()
                .controlSize(.large)
                .help("Report a problem with this extension on GitHub")

                Button {
                    onReveal()
                } label: {
                    Label("Show in Finder", systemImage: "folder")
                }
                .glassButton()
                .controlSize(.large)
                .help("Reveal container app in Finder")

                Button(role: .destructive) {
                    onUninstall()
                } label: {
                    Label("Uninstall", systemImage: "trash")
                }
                .glassButton()
                .tint(.red)
                .controlSize(.large)
                .help("Uninstall extension")
            }
        }
        .padding(16)
        .liquidGlass(cornerRadius: 16, intensity: isHovered ? .prominent : .standard)
        .scaleEffect(isHovered ? 1.003 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private var signatureBadge: (title: String, color: Color) {
        guard let sig = signatureStatus else { return ("Checking…", .secondary) }
        if !sig.isValidOnDisk { return ("Re-sign Required", .red) }
        return sig.isAdHoc ? ("Signed (Ad-hoc)", .green) : ("Signed", .green)
    }
}
