#!/bin/bash
# Publish a GitHub release of Waystation in one step.
#   ./scripts/release.sh 1.2.0 --dry-run   # test, build and make the DMG only; changes nothing in git or on GitHub
#   ./scripts/release.sh 1.2.0             # same, then bump version, commit, tag, push and create the release
set -euo pipefail

VERSION="${1:-}"
DRY_RUN=0
[[ "${2:-}" == "--dry-run" ]] && DRY_RUN=1

die() { echo "❌ $*" >&2; exit 1; }
step() { echo; echo "▶ $*"; }

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Usage: $0 X.Y.Z [--dry-run]"
TAG="v$VERSION"
cd "$(dirname "$0")/.."

PBXPROJ="Waystation.xcodeproj/project.pbxproj"
SCHEME="MyApp"
BUILD_DIR="build/release"
DMG="dist/Waystation-$TAG.dmg"

# --- checks: nothing below runs if any of these fail ---
command -v xcodebuild >/dev/null || die "xcodebuild not found (install Xcode)."
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && die "Tag $TAG already exists."
git diff --quiet && git diff --cached --quiet || die "Uncommitted changes. Commit or stash them first (git status)."
if [[ $DRY_RUN == 0 ]]; then
  [[ "$(git branch --show-current)" == "main" ]] || die "Not on main."
  command -v gh >/dev/null || die "GitHub CLI missing: brew install gh && gh auth login"
  gh auth status >/dev/null 2>&1 || die "Not logged in to GitHub CLI: gh auth login"
  git fetch -q origin main
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || die "Local main differs from origin/main. Pull or push first."
fi

OLD_VERSION=$(grep -m1 -oE 'MARKETING_VERSION = [^;]+' "$PBXPROJ" | cut -d' ' -f3)
OLD_BUILD=$(grep -m1 -oE 'CURRENT_PROJECT_VERSION = [0-9]+' "$PBXPROJ" | cut -d' ' -f3)
BUILD=$((OLD_BUILD + 1))
PREV_TAG=$(git describe --tags --abbrev=0 2>/dev/null || true)
echo "Waystation $OLD_VERSION (build $OLD_BUILD) → $VERSION (build $BUILD); previous tag: ${PREV_TAG:-none}"

# --- release notes from commits since the previous tag ---
NOTES="$(mktemp)"
{
  echo "## Changes"
  git log ${PREV_TAG:+$PREV_TAG..}HEAD --no-merges --pretty='- %s'
  cat <<'TXT'

## Install
1. Download `Waystation-__TAG__.dmg`, open it and drag **Waystation** to Applications.
2. The app is not notarized by Apple, so macOS blocks the first launch. Paste this in Terminal, then open the app:
   `xattr -dr com.apple.quarantine /Applications/Waystation.app`
   Or open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**.
TXT
} | sed "s/__TAG__/$TAG/" > "$NOTES"
step "Release notes:"; cat "$NOTES"

# --- test, build, package (version passed as overrides so the source is untouched until the build works) ---
step "Running tests…"
xcodebuild -project Waystation.xcodeproj -scheme "$SCHEME" -destination 'platform=macOS' test -quiet

# Ad-hoc signed: an Apple Development certificate would put its owner's email in the public download.
# The cost: macOS forgets the app's Accessibility and Automation permissions on every update.
# Coverage off: Xcode would otherwise add its counters and hundreds of this Mac's folder paths to the app.
step "Building Release…"
rm -rf "$BUILD_DIR"
xcodebuild -project Waystation.xcodeproj -scheme "$SCHEME" -configuration Release -destination 'platform=macOS' \
  -derivedDataPath "$BUILD_DIR" MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CLANG_COVERAGE_MAPPING=NO build -quiet
APP="$BUILD_DIR/Build/Products/Release/Waystation.app"
[[ -d "$APP" ]] || die "Build finished but $APP is missing."
codesign --verify --deep --strict "$APP" || die "Signature check failed for $APP."
[[ "$(codesign -dvv "$APP" 2>&1)" == *Signature=adhoc* ]] || die "$APP carries a certificate; expected an ad-hoc signature."

step "Making the DMG…"
./scripts/make-dmg.sh "$APP" "$DMG"

if [[ $DRY_RUN == 1 ]]; then
  step "Dry run OK. Nothing was committed, tagged, pushed or published."
  echo "Try the app: open \"$APP\""
  echo "Release for real: ./scripts/release.sh $VERSION"
  exit 0
fi

# --- bump, commit, tag, push, publish ---
step "Bumping version in project and README…"
sed -i '' -E "s/MARKETING_VERSION = [^;]+;/MARKETING_VERSION = $VERSION;/; s/CURRENT_PROJECT_VERSION = [0-9]+;/CURRENT_PROJECT_VERSION = $BUILD;/" "$PBXPROJ"
sed -i '' -E "s/release-[0-9]+\.[0-9]+\.[0-9]+-blue/release-$VERSION-blue/; s/Download \(v[0-9]+\.[0-9]+\.[0-9]+\)/Download ($TAG)/" README.md
git add "$PBXPROJ" README.md
git commit -q -m "chore(release): $TAG (build $BUILD)"
git tag -a "$TAG" -m "Waystation $TAG"

step "Pushing…"
git push -q origin main
git push -q origin "$TAG"

step "Creating GitHub release…"
gh release create "$TAG" "$DMG" --title "Waystation $TAG" --notes-file "$NOTES" \
  || die "Push worked but the release was not created. Retry: gh release create $TAG $DMG --title \"Waystation $TAG\" --generate-notes"
echo; echo "✅ Done: $(gh release view "$TAG" --json url -q .url)"
