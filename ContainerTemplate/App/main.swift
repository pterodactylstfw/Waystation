import AppKit
import SafariServices

// Container app for one converted extension. Opening it shows the extension in Safari's settings, then quits.
let app = NSApplication.shared
app.setActivationPolicy(.regular)

SFSafariApplication.showPreferencesForExtension(withIdentifier: Bundle.main.bundleIdentifier! + ".Extension") { error in
    let failed = error != nil
    DispatchQueue.main.async {
        if failed {
            // Safari hides extensions without an App Store or Developer ID signature until this setting is on.
            let alert = NSAlert()
            alert.messageText = "Safari does not show this extension yet"
            alert.informativeText = "In Safari, open Settings > Developer and turn on “Allow unsigned extensions”. Then turn on the extension in Settings > Extensions."
            app.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        app.terminate(nil)
    }
}
app.run()
