#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
DIST_DIR="${ROOT_DIR}/dist/installer_macos"
APP_NAME="Bo-dock Installer.app"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}"
MACOS_DIR="${APP_BUNDLE}/Contents/MacOS"
RES_DIR="${APP_BUNDLE}/Contents/Resources"
SRC_SWIFT="${SCRIPT_DIR}/BoDockMacInstaller.swift"
INFO_PLIST="${SCRIPT_DIR}/Info.plist"
BIN_NAME="BoDockMacInstaller"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: build_mac_installer.sh must be run on macOS (Darwin)." >&2
  exit 1
fi

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Error: swiftc not found. Install Xcode Command Line Tools (xcode-select --install)." >&2
  exit 1
fi

echo "=== Building Bo-dock macOS Online Installer ==="
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RES_DIR}"

TMP_BUILD="$(mktemp -d)"
trap 'rm -rf "${TMP_BUILD}"' EXIT

# Build Universal binary (arm64 + x86_64) when both targets succeed; otherwise fallback to host arch
ARM_BIN="${TMP_BUILD}/${BIN_NAME}_arm64"
X64_BIN="${TMP_BUILD}/${BIN_NAME}_x86_64"

if swiftc -O -target arm64-apple-macos12.0 -framework Cocoa -framework WebKit "${SRC_SWIFT}" -o "${ARM_BIN}" 2>/dev/null \
   && swiftc -O -target x86_64-apple-macos12.0 -framework Cocoa -framework WebKit "${SRC_SWIFT}" -o "${X64_BIN}" 2>/dev/null; then
  echo "Creating Universal binary (arm64 + x86_64)..."
  lipo -create "${ARM_BIN}" "${X64_BIN}" -output "${MACOS_DIR}/${BIN_NAME}"
else
  echo "Building native architecture binary..."
  swiftc -O -framework Cocoa -framework WebKit "${SRC_SWIFT}" -o "${MACOS_DIR}/${BIN_NAME}"
fi

chmod +x "${MACOS_DIR}/${BIN_NAME}"
cp "${INFO_PLIST}" "${APP_BUNDLE}/Contents/Info.plist"

# Ad-hoc sign so Gatekeeper/local execution has a valid bundle signature
codesign --force --deep --sign - "${APP_BUNDLE}"

ZIP_OUT="${DIST_DIR}/BoDock-Online-Installer-macOS.zip"
rm -f "${ZIP_OUT}"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "${APP_BUNDLE}" "${ZIP_OUT}"

echo "=== Built successfully ==="
echo "App Bundle : ${APP_BUNDLE}"
echo "ZIP Archive: ${ZIP_OUT}"
