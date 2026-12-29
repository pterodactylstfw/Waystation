import SwiftUI

/// Shows the whole report, editable, before it opens as a prefilled public GitHub issue.
public struct ProblemReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var text: String

    public init(report: ProblemReport) {
        _title = State(initialValue: report.title)
        _text = State(initialValue: report.body)
    }

    public var body: some View {
        let url = ProblemReport.issueURL(title: title, body: text)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Report a Problem").font(.title2).fontWeight(.bold)
                Text("Say what happened, then check the rest. GitHub issues are public: your name, email and folder paths were taken out, but remove anything else you don't want to share.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            TextField("Title", text: $title)
                .textFieldStyle(.roundedBorder)

            TextEditor(text: $text)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 8))
                .accessibilityLabel("Report text")

            Text(url == nil
                 ? "This is too long for GitHub's link. Delete some log lines to continue."
                 : "GitHub opens in your browser, and nothing is posted until you submit it there. The text is also copied, in case GitHub asks you to sign in first.")
                .font(.caption)
                .foregroundStyle(url == nil ? .orange : .secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .glassButton()
                Spacer()
                Button("Continue on GitHub") {
                    guard let url else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    NSWorkspace.shared.open(url)
                    dismiss()
                }
                .glassButton(prominent: true)
                .disabled(url == nil)
            }
        }
        .padding(24)
        .frame(width: 640, height: 560)
    }
}
