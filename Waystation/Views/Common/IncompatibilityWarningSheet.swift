import SwiftUI

/// Warning sheet displayed when an extension uses Chrome APIs unsupported in Safari.
/// Conforms to Story 1.3 acceptance criteria.
public struct IncompatibilityWarningSheet: View {
    public let extensionName: String
    public let incompatibleAPIs: [String]
    /// Set for extensions tested and known not to do their main job in Safari.
    public let limitation: String?
    public let onProceed: () -> Void
    public let onCancel: () -> Void

    public init(
        extensionName: String,
        incompatibleAPIs: [String],
        limitation: String? = nil,
        onProceed: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.extensionName = extensionName
        self.incompatibleAPIs = incompatibleAPIs
        self.limitation = limitation
        self.onProceed = onProceed
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.orange)

            VStack(spacing: 6) {
                Text(limitation == nil ? "Incompatible Chrome APIs Detected" : "'\(extensionName)' Doesn't Work in Safari")
                    .font(.title2)
                    .fontWeight(.bold)
                    .multilineTextAlignment(.center)

                Text(limitation ?? "'\(extensionName)' requests APIs that are not supported by Apple Safari. Some capabilities may not function or may be silently ignored.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
            }

            if !incompatibleAPIs.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Unsupported APIs requested:")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(incompatibleAPIs, id: \.self) { api in
                                HStack(spacing: 8) {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.red)
                                        .font(.caption)

                                    Text(api)
                                        .font(.system(.body, design: .monospaced))
                                        .foregroundStyle(.primary)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 140)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                    )
                }
                .frame(maxWidth: .infinity)
            }

            HStack(spacing: 12) {
                Button("Cancel", role: .cancel) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.glass)

                Spacer()

                Button {
                    onProceed()
                } label: {
                    Text("Proceed Anyway")
                        .fontWeight(.semibold)
                }
                .buttonStyle(.glassProminent)
                .tint(.orange)
            }
            .padding(.top, 8)
        }
        .padding(28)
        .frame(width: 480)
    }
}
