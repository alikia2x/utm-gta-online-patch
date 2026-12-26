#!/usr/bin/env bash
set -euo pipefail

# UTM-GTA Patch Installer for macOS
# Creates a separate UTM-GTA.app from your installed UTM 5.0.9 without
# modifying the original UTM.app or any VM files.

EXPECTED_UTM_VERSION="5.0.9"
EXPECTED_UTM_BUILD="132"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PAYLOAD_BIN="$SCRIPT_DIR/payload/QEMURenderServer"
PAYLOAD_SHA="$SCRIPT_DIR/payload/QEMURenderServer.sha256"
ENT_DIR="$SCRIPT_DIR/entitlements"

UTM_APP=""
TARGET_APP=""
SKIP_VERSION_CHECK=0
UNINSTALL=0

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --utm <path>            Path to official UTM.app (default: /Applications/UTM.app)
  --target <path>         Destination path (default: /Applications/UTM-GTA.app)
  --skip-version-check    Allow patching UTM versions other than ${EXPECTED_UTM_VERSION}
  --uninstall             Remove UTM-GTA.app (leaves original UTM.app untouched)
  -h, --help              Show this help message
EOF
}

die() {
  printf '\nError: %s\n' "$*" >&2
  exit 1
}

info() {
  printf '==> %s\n' "$*"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --utm)
      [ $# -ge 2 ] || die "--utm requires a path."
      UTM_APP="$2"
      shift 2
      ;;
    --target)
      [ $# -ge 2 ] || die "--target requires a path."
      TARGET_APP="$2"
      shift 2
      ;;
    --skip-version-check)
      SKIP_VERSION_CHECK=1
      shift
      ;;
    --uninstall)
      UNINSTALL=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "Unknown option: $1 (run with --help for usage)"
      ;;
  esac
done

if [ "$(uname -s)" != "Darwin" ]; then
  die "This installer only runs on macOS."
fi

if [ -z "$TARGET_APP" ]; then
  if [ -w "/Applications" ] || [ -w "/Applications/UTM-GTA.app" ]; then
    TARGET_APP="/Applications/UTM-GTA.app"
  else
    mkdir -p "$HOME/Applications"
    TARGET_APP="$HOME/Applications/UTM-GTA.app"
    info "/Applications is not writable; installing to $TARGET_APP instead."
  fi
fi

if [ "$UNINSTALL" -eq 1 ]; then
  if pgrep -f "$TARGET_APP/Contents/MacOS/UTM" >/dev/null 2>&1 || \
     pgrep -f "$TARGET_APP/Contents/XPCServices/QEMUHelper.xpc" >/dev/null 2>&1; then
    die "UTM-GTA is currently running. Quit UTM-GTA first, then try again."
  fi
  if [ -d "$TARGET_APP" ]; then
    rm -rf "$TARGET_APP"
    info "Removed $TARGET_APP. Your original UTM app and VMs were not touched."
  else
    info "Nothing to remove ($TARGET_APP was not found)."
  fi
  exit 0
fi

if [ -z "$UTM_APP" ]; then
  if [ -d "/Applications/UTM.app" ]; then
    UTM_APP="/Applications/UTM.app"
  elif [ -d "$HOME/Applications/UTM.app" ]; then
    UTM_APP="$HOME/Applications/UTM.app"
  else
    die "UTM.app was not found in /Applications or ~/Applications. Install official UTM ${EXPECTED_UTM_VERSION} first."
  fi
fi

[ -d "$UTM_APP" ] || die "UTM.app not found at $UTM_APP."
[ -f "$UTM_APP/Contents/Info.plist" ] || die "Invalid UTM app bundle at $UTM_APP."
[ -f "$PAYLOAD_BIN" ] || die "Patch files are incomplete. Re-download and unzip the release archive."
[ -f "$PAYLOAD_SHA" ] || die "Patch checksum file is missing. Re-download and unzip the release archive."

for ent in UTM-unsigned.entitlements QEMUHelper-unsigned.entitlements \
           QEMULauncher-unsigned.entitlements QEMURenderServer-unsigned.entitlements \
           utmctl-unsigned.entitlements; do
  [ -f "$ENT_DIR/$ent" ] || die "Patch files are incomplete (missing signing template)."
done

if pgrep -f "$TARGET_APP/Contents/MacOS/UTM" >/dev/null 2>&1 || \
   pgrep -f "$TARGET_APP/Contents/XPCServices/QEMUHelper.xpc" >/dev/null 2>&1; then
  die "UTM-GTA is currently running. Shut down your VM and quit UTM-GTA first."
fi

UTM_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$UTM_APP/Contents/Info.plist" 2>/dev/null || echo 'unknown')"
UTM_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$UTM_APP/Contents/Info.plist" 2>/dev/null || echo 'unknown')"
info "Found UTM ${UTM_VER} at $UTM_APP"

if [ "$SKIP_VERSION_CHECK" -ne 1 ]; then
  if [ "$UTM_VER" != "$EXPECTED_UTM_VERSION" ] || [ "$UTM_BUILD" != "$EXPECTED_UTM_BUILD" ]; then
    die "This patch is built for UTM ${EXPECTED_UTM_VERSION} (build ${EXPECTED_UTM_BUILD}), but found ${UTM_VER} (build ${UTM_BUILD})."
  fi
fi

[ -d "$UTM_APP/Contents/Frameworks/vulkan.1.framework" ] || \
  die "This copy of UTM does not match the expected macOS 5.0.9 layout."

info "Verifying patch integrity..."
(cd "$SCRIPT_DIR/payload" && /usr/bin/shasum -a 256 -c "$(basename "$PAYLOAD_SHA")" >/dev/null) || \
  die "Patch verification failed. Your download may be corrupted."

run_codesign() {
  local out
  if ! out="$(/usr/bin/codesign "$@" 2>&1)"; then
    printf '\n%s\n' "$out" >&2
    die "Code signing failed."
  fi
}

# Stage and sign inside /tmp so iCloud-synced folders (such as Desktop) cannot
# attach extended attributes during signing.
TARGET_PARENT="$(dirname "$TARGET_APP")"
mkdir -p "$TARGET_PARENT"
STAGING_DIR="$(mktemp -d "/tmp/utm-gta-staging.XXXXXX")"
STAGING_APP="$STAGING_DIR/UTM-GTA.app"
cleanup() {
  /bin/rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

info "Creating a separate copy of UTM (your original UTM app will not be modified)..."
/usr/bin/ditto "$UTM_APP" "$STAGING_APP"

/usr/bin/xattr -cr "$STAGING_APP" || true
find "$STAGING_APP" -name 'embedded.provisionprofile' -delete

RENDER_SERVER_DST="$STAGING_APP/Contents/XPCServices/QEMUHelper.xpc/Contents/MacOS/QEMURenderServer.app/Contents/MacOS/QEMURenderServer"
[ -f "$RENDER_SERVER_DST" ] || die "Unexpected UTM app layout."

info "Applying graphics patch..."
cp "$PAYLOAD_BIN" "$RENDER_SERVER_DST"
chmod 755 "$RENDER_SERVER_DST"

/usr/libexec/PlistBuddy -c "Set :AppGroupIdentifier invalid.com.utmapp.UTM" "$STAGING_APP/Contents/Info.plist"
if /usr/libexec/PlistBuddy -c "Print :CFBundleDisplayName" "$STAGING_APP/Contents/Info.plist" >/dev/null 2>&1; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName UTM-GTA" "$STAGING_APP/Contents/Info.plist"
else
  /usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string UTM-GTA" "$STAGING_APP/Contents/Info.plist"
fi

info "Signing UTM-GTA locally (this takes about 10-20 seconds)..."

while IFS= read -r -d '' dylib; do
  run_codesign --force --sign - --timestamp=none "$dylib"
done < <(find "$STAGING_APP/Contents/Frameworks" -type f -name '*.dylib' -print0)

while IFS= read -r -d '' fw; do
  run_codesign --force --sign - --timestamp=none "$fw"
done < <(find "$STAGING_APP" -type d -path '*/Frameworks/*.framework' -print0)

run_codesign --force --sign - \
  --entitlements "$ENT_DIR/QEMULauncher-unsigned.entitlements" \
  --timestamp=none --options runtime \
  "$STAGING_APP/Contents/XPCServices/QEMUHelper.xpc/Contents/MacOS/QEMULauncher.app"

run_codesign --force --sign - \
  --entitlements "$ENT_DIR/QEMURenderServer-unsigned.entitlements" \
  --timestamp=none --options runtime \
  "$STAGING_APP/Contents/XPCServices/QEMUHelper.xpc/Contents/MacOS/QEMURenderServer.app"

run_codesign --force --sign - \
  --entitlements "$ENT_DIR/QEMUHelper-unsigned.entitlements" \
  --timestamp=none --options runtime \
  "$STAGING_APP/Contents/XPCServices/QEMUHelper.xpc"

run_codesign --force --sign - \
  --entitlements "$ENT_DIR/utmctl-unsigned.entitlements" \
  --timestamp=none --options runtime \
  "$STAGING_APP/Contents/MacOS/utmctl"

run_codesign --force --sign - \
  --entitlements "$ENT_DIR/UTM-unsigned.entitlements" \
  --timestamp=none --options runtime \
  "$STAGING_APP"

info "Verifying app signature..."
run_codesign --verify --deep --strict "$STAGING_APP"

if [ -d "$TARGET_APP" ]; then
  /bin/rm -rf "$TARGET_APP"
fi
mv "$STAGING_APP" "$TARGET_APP"

cat <<EOF

UTM-GTA is ready at:
  $TARGET_APP

Before starting Windows in UTM-GTA:
  1. Open UTM-GTA (your existing VMs appear automatically).
  2. Right-click your Windows VM -> Edit -> Network -> change Network Mode
     from "Shared Network" to "Emulated VLAN", then save.
  3. Boot Windows and launch GTA V Enhanced Online with BattlEye enabled.

EOF
