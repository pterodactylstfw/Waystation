#!/bin/bash
# Prototype check in the real Safari: try.sh build | install | remove
set -euo pipefail
cd "$(dirname "$0")/../.."
APP="$PWD/build/WaystationNoXcodeTest.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

remove() {
  [ -d "$APP" ] || return 0
  pluginkit -r "$APP/Contents/PlugIns/Extension.appex" 2>/dev/null || true
  "$LSREGISTER" -u "$APP" 2>/dev/null || true
  rm -rf "$APP"
}

build() {
  remove
  ./scripts/build-container-template.sh build/ContainerTemplate
  local src=Waystation
  xcrun swiftc -default-isolation MainActor -o build/container-prototype scripts/container-prototype/main.swift \
    $src/Services/Converter/{ContainerTemplate,ProcessRunner}.swift $src/Services/Signing/SigningManager.swift \
    $src/Services/Registry/ExtensionRegistry.swift $src/Models/{WaystationError,InstalledExtension}.swift
  # From here on nothing from Xcode is used.
  build/container-prototype build/ContainerTemplate scripts/container-prototype/test-extension \
    "Waystation No-Xcode Test" org.waystation.prototype.test "$APP"
}

case "${1:-}" in
  build) build ;;
  install) build; "$LSREGISTER" -f "$APP"; pluginkit -a "$APP/Contents/PlugIns/Extension.appex"; open "$APP" ;;
  remove) remove; echo "Removed the test extension." ;;
  *) echo "usage: try.sh build | install | remove"; exit 2 ;;
esac
