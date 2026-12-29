<div align="center">

<img src="Waystation/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png" width="128" height="128" alt="Waystation Icon" style="border-radius: 22%; box-shadow: 0 8px 24px rgba(0,0,0,0.15);" />

# Waystation

**Chrome Web Store extensions → Safari. One click.**

[![Release](https://img.shields.io/badge/release-1.4.1-blue.svg?style=flat-square)](https://github.com/pterodactylstfw/Waystation/releases)
[![Platform](https://img.shields.io/badge/platform-macOS%2015%2B-blue.svg?style=flat-square)](https://apple.com/macos)
[![Swift](https://img.shields.io/badge/Swift-5-orange.svg?style=flat-square)](https://swift.org)
[![License](https://img.shields.io/badge/license-MIT-green.svg?style=flat-square)](LICENSE)

[Download (v1.4.1)](https://github.com/pterodactylstfw/Waystation/releases/latest) · [Getting Started](#getting-started) · [Which extensions work](COMPATIBILITY.md) · [Building From Source](#building-from-source)

<br/>

https://github.com/user-attachments/assets/1d5c82ff-1ccf-496d-ad5b-0f3f1b566d3e

</div>

---

## What is this?

Apple ships `safari-web-extension-converter` but actually using it means: downloading CRX files by hand, unpacking them, running terminal commands, patching Xcode projects, dealing with code-signing, and re-doing the signing every time Safari or macOS gets picky about it.

Waystation wraps that entire workflow into a native Mac app. Browse the Chrome Web Store, click "Add to Safari", done.

---

## Features

- **Built-in Chrome Web Store browser** — browse and install extensions without leaving the app. A native "Add to Safari" button is injected directly on extension pages.
- **Drag & drop** — already have a `.crx`, `.zip`, or unpacked extension folder? Drop it in.
- **Import from another browser** — pick from the extensions you already have in Chrome, Brave, Edge or Arc. Ones that came from Microsoft's Edge Add-ons store are listed but have to be found in the Chrome Web Store.
- **Compatibility checks** — manifests are inspected before conversion. You'll know upfront if an extension uses Chrome-only APIs (`side_panel`, `oauth2`, …) that won't work in Safari. Manifest V3 `"type": "module"` background workers and `"world": "MAIN"` content scripts are supported. See [which extensions have been tested](COMPATIBILITY.md).
- **Automatic updates** — Waystation checks the Chrome Web Store every 6 hours, even while it is closed, and reinstalls newer versions through the same pipeline (turn off in Settings → Updates). If a new version uses Chrome-only APIs, it waits until you open Waystation and confirm. The Library also shows an **Update to vX** button for manual updates.
- **New version notice** — Waystation tells you when a newer Waystation is out and links to the download.
- **Report a problem** — opens a GitHub issue with the extension, versions and log filled in. Your name, email and paths are removed, and you edit the text before anything is sent.
- **No Xcode needed** — Waystation includes a ready-made container app and signs it with the `codesign` tool that comes with macOS.
- **Automatic code-signing** — signs on your Mac without a certificate (ad-hoc). If your Keychain has an Apple Development certificate, it uses that one.
- **Automatic re-signing** — a background `launchd` agent periodically re-signs every installed extension and verifies the signature with `codesign`, so they keep loading. The Library shows a signature status badge for each one.
- **Safari persistence helper** — monitors Safari's lifecycle and can help toggle "Allow Unsigned Extensions" without manual steps.
- **Liquid Glass UI** — native macOS 26 design throughout, with a frosted look on macOS 15.

Conversion and signing run on your Mac. Waystation has no accounts, servers or telemetry of its own. It connects to Google only for the Chrome Web Store, extension downloads and update checks, which send the IDs and versions of your installed extensions. It also asks GitHub, on launch and every 6 hours while open, whether a newer Waystation exists; that request sends nothing about your extensions, and you can turn it off in Settings → Updates.

---

## Getting Started

### Prerequisites

- **macOS 15 or later** on a Mac with Apple silicon (macOS 15 support is new and not yet tested on a real macOS 15 Mac)

### Installing Waystation

1. Download the DMG from the [latest release](https://github.com/pterodactylstfw/Waystation/releases/latest), open it and drag **Waystation** to Applications.
2. Open it. The app is not notarized by Apple, so macOS blocks the first launch. Click **Done**, not "Move to Trash".
3. Go to **System Settings → Privacy & Security**, scroll down to Security and click **Open Anyway**. The button is only there for about an hour after you tried to open the app.
4. Confirm, and enter your password if asked. After that, Waystation opens normally.

To skip steps 2–4, paste this in Terminal before the first launch. It removes the quarantine mark from Waystation only, so do it only if you trust the copy you downloaded:

```bash
xattr -dr com.apple.quarantine /Applications/Waystation.app
```

If you'd rather not run an app Apple hasn't checked, [build it from source](#building-from-source).

### Safari Setup (one-time)

Waystation walks you through this on the first launch. You can reopen it from Help → First Steps.

Converted extensions do not come from the App Store, so Safari has to be told to allow them:

1. Safari → Settings (`⌘,`) → Advanced → enable **"Show features for web developers"**
2. Menu bar → Develop → check **"Allow Unsigned Extensions"** (requires password)

> [!IMPORTANT]
> Safari resets the "Allow Unsigned Extensions" flag every time it fully quits (`⌘Q`). To avoid this, close windows with **`⌘W`** instead — Safari stays in memory and your extensions keep working.

### Installing an Extension

1. Open Waystation → **Store** tab
2. Find an extension (the [compatibility list](COMPATIBILITY.md) shows what has been tested)
3. Click **"Add to Safari"**
4. Waystation downloads the CRX, puts it in a container app, and signs it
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

Building Waystation itself needs Xcode. You can also open `Waystation.xcodeproj` in Xcode and hit `⌘R`.

### Publishing a release

```bash
./scripts/release.sh 1.2.0 --dry-run   # tests, Release build and DMG only
./scripts/release.sh 1.2.0             # also bumps the version, commits, tags, pushes and runs `gh release create`
```

Needs the [GitHub CLI](https://cli.github.com) (`brew install gh && gh auth login`). The DMG lands in `dist/`.

---

## How It Works

Under the hood, Waystation:

1. Downloads `.crx` binaries from Google's CDN (`clients2.google.com`)
2. Extracts and validates the extension manifest
3. Adds stand-ins for Chrome APIs that Safari does not have
4. Copies its own precompiled container app (source in [`ContainerTemplate/`](ContainerTemplate)) and puts the extension's files, name and ID in it
5. Signs both the `.app` and `.appex` bundles with `codesign`, ad-hoc or with your certificate
6. Registers the result with macOS LaunchServices so Safari picks it up

No provisioning profile is involved, so there is no 7-day limit. Ad-hoc signatures do not expire; an Apple Development certificate does after about a year. The background `launchd` agent (`org.waystation.autoresign`, installed to `~/Library/LaunchAgents/`) re-signs on the interval set in Settings as a safety net. A second agent, `org.waystation.autoupdate`, updates extensions; its log is `~/Library/Logs/Waystation/autoupdate.log`.

---

## 🔒 Security & Privacy

- All conversions and signing happen on your machine; your extensions' files are never uploaded
- Extension archives come directly from Google's official CDN
- No analytics, telemetry or tracking by Waystation; the Store tab is Google's own website
- See [SECURITY.md](SECURITY.md) for what the app touches on your Mac and how to report a vulnerability

---

## ⚖️ Disclaimer

Waystation is an independent open-source project. Not affiliated with Apple or Google.

Chrome, Chrome Web Store, Safari, and macOS are trademarks of their respective owners. This tool is intended for personal use, interoperability, and testing. You're responsible for respecting the licenses of any extensions you convert.

---

## 📄 License

MIT — see [LICENSE](LICENSE) for details.
