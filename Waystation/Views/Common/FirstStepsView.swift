import SwiftUI

/// Three-step setup shown on the first launch, and again from the Help menu.
public struct FirstStepsView: View {
    let onOpenStore: () -> Void
    let onImport: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0

    public init(onOpenStore: @escaping () -> Void, onImport: @escaping () -> Void) {
        self.onOpenStore = onOpenStore
        self.onImport = onImport
    }

    private struct Step {
        let symbol: String
        let title: String
        let lines: [String]
    }

    private let steps = [
        Step(symbol: "gearshape.2", title: "Turn on Safari's developer features", lines: [
            "In Safari, choose Safari > Settings from the menu bar.",
            "Open the Advanced tab.",
            "Check \"Show features for web developers\".",
        ]),
        Step(symbol: "lock.open", title: "Allow unsigned extensions", lines: [
            "Still in Safari's Settings, open the Developer tab.",
            "Check \"Allow unsigned extensions\" and confirm with your password or Touch ID.",
            "Safari turns this off every time you quit it. Close its windows with ⌘W instead of quitting with ⌘Q and it stays on.",
        ]),
        Step(symbol: "puzzlepiece.extension", title: "Add your first extension", lines: [
            "Find one in the Store tab and click \"Add to Safari\", or import the ones you use in another browser.",
            "When Waystation finishes, open Safari's Settings, then Extensions, and turn it on.",
        ]),
    ]

    public var body: some View {
        let current = steps[step]
        VStack(alignment: .leading, spacing: 20) {
            Text("Step \(step + 1) of \(steps.count)")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(spacing: 14) {
                Image(systemName: current.symbol)
                    .font(.system(size: 30))
                    .foregroundStyle(.tint)
                    .frame(width: 44)
                    .accessibilityHidden(true)
                Text(current.title).font(.title2).fontWeight(.bold)
            }

            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(current.lines.enumerated()), id: \.offset) { index, line in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(index + 1).").foregroundStyle(.secondary).monospacedDigit()
                        Text(line).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if step < 2 {
                Button("Open Safari", systemImage: "safari") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Safari.app"))
                }
                .glassButton()
            } else {
                Button("Import from Another Browser", systemImage: "square.and.arrow.down.on.square") {
                    dismiss()
                    onImport()
                }
                .glassButton()
            }

            Spacer(minLength: 0)

            HStack {
                Button(step == 0 ? "Skip" : "Back") {
                    if step == 0 { dismiss() } else { step -= 1 }
                }
                .glassButton()
                Spacer()
                Button(step == 2 ? "Open the Store" : "Next") {
                    if step == 2 {
                        dismiss()
                        onOpenStore()
                    } else {
                        step += 1
                    }
                }
                .glassButton(prominent: true)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 520, height: 400)
        .onExitCommand { dismiss() }
    }
}
