# Security Policy

## Reporting a vulnerability

Report it privately on GitHub: open the repository's Security tab and click [**Report a vulnerability**](https://github.com/pterodactylstfw/Waystation/security/advisories/new). Only the maintainers can see the report. Please don't open a public issue for a security problem.

Include the Waystation and macOS versions, the steps to reproduce, and what an attacker could do. If a specific extension triggers it, add its Chrome Web Store link.

For ordinary bugs, use [Issues](https://github.com/pterodactylstfw/Waystation/issues).

## Supported versions

Only the [latest release](https://github.com/pterodactylstfw/Waystation/releases/latest) gets security fixes. Older versions don't; please update first.

## What Waystation does on your Mac

Waystation is not sandboxed and runs with your user account's permissions. It needs that to sign and install extensions. It never runs `sudo`.

**It runs** macOS's own command-line tools: `codesign`, and the tools that register extensions with Safari.

**It writes to:**

- `~/Library/Application Support/Waystation/`: converted extensions and the list of what is installed
- `~/Library/Caches/org.waystation.app/`: downloads and build files
- `~/Library/LaunchAgents/org.waystation.autoresign.plist`: background re-signing, on by default, can be turned off in Settings
- `~/Library/LaunchAgents/org.waystation.autoupdate.plist`: background extension updates, on by default, can be turned off in Settings
- `~/Library/Logs/Waystation/`: logs from that background job

**It reads** your code-signing identities through macOS's `security` tool, to pick one for `codesign`. If you use Import from Another Browser, it also reads the manifests of the extensions in your Chrome, Brave, Edge and Arc profiles.

**It controls Safari only if you grant Accessibility access.** That access is optional. Waystation uses it to read and switch on Safari's "Allow unsigned extensions" setting.

**It connects to Google.** The Store tab is the real Chrome Web Store website. Downloads and update checks go to `clients2.google.com`, and update checks send the ID and version of each installed Web Store extension. Waystation has no server and no telemetry of its own.

**It connects to GitHub** (`api.github.com`) on launch and every 6 hours while open, to see whether a newer Waystation release exists. You can turn this off in Settings → Updates. It never downloads or installs one by itself.

## Known limits

- Release builds are not notarized by Apple. The [README](README.md#installing-waystation) explains the first launch.
- Waystation downloads extensions over HTTPS but does not verify the signature inside the `.crx` file.
- Waystation does not review what an extension does. A converted extension gets the website access you allow in Safari, so only install ones you trust.
- "Allow unsigned extensions" applies to all of Safari, not only to extensions from Waystation.
