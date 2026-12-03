<div align="center">

<img src="Waystation/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png" width="128" height="128" alt="Waystation Icon" style="border-radius: 22%; box-shadow: 0 8px 24px rgba(0,0,0,0.15);" />

# Waystation

**Chrome Web Store extensions → Safari. One click.**

[![Release](https://img.shields.io/badge/release-1.2.0-blue.svg?style=flat-square)](https://github.com/pterodactylstfw/Waystation/releases)
[![Platform](https://img.shields.io/badge/platform-macOS%2026.6%2B-blue.svg?style=flat-square)](https://apple.com/macos)
[![Swift](https://img.shields.io/badge/Swift-5-orange.svg?style=flat-square)](https://swift.org)
[![License](https://img.shields.io/badge/license-MIT-green.svg?style=flat-square)](LICENSE)

[Download (v1.2.0)](https://github.com/pterodactylstfw/Waystation/releases/latest) · [Getting Started](#getting-started) · [Building From Source](#building-from-source)

<br/>

https://github.com/user-attachments/assets/a8bf9932-aa1b-42ce-a4b3-53e3e9a865f5

</div>

---

## What is this?

Apple ships `safari-web-extension-converter` but actually using it means: downloading CRX files by hand, unpacking them, running terminal commands, patching Xcode projects, dealing with code-signing, and re-doing the signing every time Safari or macOS gets picky about it.

Waystation wraps that entire workflow into a native Mac app. Browse the Chrome Web Store, click "Add to Safari", done.

---

## Features

- **Built-in Chrome Web Store browser** — browse and install extensions without leaving the app. A native "Add to Safari" button is injected directly on extension pages.
- **Drag & drop** — already have a `.crx`, `.zip`, or unpacked extension folder? Drop it in.
- **Compatibility checks** — manifests are inspected before conversion. You'll know upfront if an extension uses Chrome-only APIs (`side_panel`, `oauth2`, …) that won't work in Safari. Manifest V3 `"type": "module"` background workers and `"world": "MAIN"` content scripts are supported.
- **Automatic updates** — while Waystation is open it checks the Chrome Web Store on launch and every 6 hours and reinstalls newer versions through the same pipeline (turn off in Settings → General). The Library also shows an **Update to vX** button for manual updates.
- **Open in Xcode** — if a conversion build fails, open the generated project directly to see what went wrong.
- **Automatic code-signing** — detects your Apple Development certificate from Keychain. Falls back to ad-hoc signing if you don't have one.
- **Automatic re-signing** — a background `launchd` agent periodically re-signs every installed extension and verifies the signature with `codesign`, so they keep loading. The Library shows a signature status badge for each one.
- **Safari persistence helper** — monitors Safari's lifecycle and can help toggle "Allow Unsigned Extensions" without manual steps.
- **Liquid Glass UI** — native macOS 26 design throughout.
- **System Doctor** — one-click diagnostic that checks if Xcode CLT, `safari-web-extension-converter`, and Safari developer mode are set up correctly. Offers remediation if not.

Everything runs locally. No accounts, no telemetry, no data leaving your machine.

---

## Getting Started

### Prerequisites

- **macOS 26.6+** (Tahoe)
- **Xcode** (full install — needed for `safari-web-extension-converter`)
- **Xcode Command Line Tools**:
  ```bash
  xcode-select --install
  ```

### Safari Setup (one-time)

Converted extensions are signed with your personal dev certificate, so Safari needs developer mode enabled:

1. Safari → Settings (`⌘,`) → Advanced → enable **"Show features for web developers"**
2. Menu bar → Develop → check **"Allow Unsigned Extensions"** (requires password)

> [!IMPORTANT]
> Safari resets the "Allow Unsigned Extensions" flag every time it fully quits (`⌘Q`). To avoid this, close windows with **`⌘W`** instead — Safari stays in memory and your extensions keep working.

### Installing an Extension

1. Open Waystation → **Store** tab
2. Find an extension (Dark Reader, uBlock Origin, SponsorBlock, etc.)
3. Click **"Add to Safari"**
4. Waystation downloads the CRX, converts it, builds the container app, and signs it
5. Enable the extension in Safari → Settings → Extensions

That's it. The extension shows up in your Library with a signing status badge.

---

## Building From Source

```bash
git clone https://github.com/pterodactylstfw/Waystation.git
cd Waystation

# Debug build
xcodebuild -scheme MyApp -destination 'platform=macOS' build

# Release build
xcodebuild -scheme MyApp -configuration Release -destination 'platform=macOS' build
```

Or open `Waystation.xcodeproj` in Xcode and hit `⌘R`.

### Publishing a release

```bash
./scripts/release.sh 1.2.0 --dry-run   # tests, Release build and zip only
./scripts/release.sh 1.2.0             # also bumps the version, commits, tags, pushes and runs `gh release create`
```

Needs the [GitHub CLI](https://cli.github.com) (`brew install gh && gh auth login`). The zip lands in `dist/`.

---

## How It Works

Under the hood, Waystation:

1. Downloads `.crx` binaries from Google's CDN (`clients2.google.com`)
2. Extracts and validates the extension manifest
3. Runs `xcrun safari-web-extension-converter` to generate an Xcode project
4. Patches the generated `project.pbxproj` (deployment target, bundle IDs)
5. Builds the `.app` container with `xcodebuild`
6. Signs both the `.app` and `.appex` bundles with your local identity
7. Registers the result with macOS LaunchServices so Safari picks it up

Builds are signed directly with your Apple Development certificate (no provisioning profile), so there is no 7-day limit; only the certificate itself expires (about a year). The background `launchd` agent (`org.waystation.autoresign`, installed to `~/Library/LaunchAgents/`) re-signs on the interval set in Settings as a safety net.

---

## 🔒 Security & Privacy

- All conversions and signing happen on your machine — nothing is uploaded anywhere
- Extension archives come directly from Google's official CDN
- Conversions use Apple's built-in `xcrun safari-web-extension-converter`
- No analytics, no telemetry, no tracking

---

## ⚖️ Disclaimer

Waystation is an independent open-source project. Not affiliated with Apple or Google.

Chrome, Chrome Web Store, Safari, and macOS are trademarks of their respective owners. This tool is intended for personal use, interoperability, and testing. You're responsible for respecting the licenses of any extensions you convert.

---

## 📄 License

MIT — see [LICENSE](LICENSE) for details.
