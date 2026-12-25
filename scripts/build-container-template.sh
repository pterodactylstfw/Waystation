#!/bin/bash
# Compiles the container app that Waystation ships, so users need no Xcode. Run by developers only.
# The output folder has no .app suffix on purpose: LaunchServices must not register the template itself.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-build/ContainerTemplate}"
rm -rf "$OUT"
APPEX="$OUT/Contents/PlugIns/Extension.appex/Contents"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources" "$APPEX/MacOS" "$APPEX/Resources"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
for arch in arm64 x86_64; do
  target="$arch-apple-macos14.0"
  xcrun swiftc -O -target "$target" ContainerTemplate/App/main.swift -o "$TMP/app-$arch"
  xcrun swiftc -O -target "$target" -parse-as-library -application-extension -module-name WaystationExtension \
    -Xlinker -e -Xlinker _NSExtensionMain \
    ContainerTemplate/Extension/SafariWebExtensionHandler.swift -o "$TMP/ext-$arch"
done
xcrun lipo -create "$TMP"/app-* -output "$OUT/Contents/MacOS/Container"
xcrun lipo -create "$TMP"/ext-* -output "$APPEX/MacOS/Extension"
cp ContainerTemplate/App/Info.plist "$OUT/Contents/Info.plist"
cp ContainerTemplate/Extension/Info.plist "$APPEX/Info.plist"
printf 'APPL????' > "$OUT/Contents/PkgInfo"
echo "Built $OUT"
