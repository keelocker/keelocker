#!/bin/bash
# Run from any directory. Only developer-id packaging submits a DMG to Apple.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="$(cd "${KEELOCKER_RELEASE_SOURCE:-$ROOT}" && pwd)"
cd "$SOURCE"
MODE="${1:-help}"
ARCHS="${KEELOCKER_RELEASE_ARCHS:-arm64 x86_64}"
OUTPUT="${KEELOCKER_RELEASE_OUTPUT:-}"
export KEELOCKER_DISTRIBUTION="${KEELOCKER_DISTRIBUTION-adhoc}"

die() { echo "release: $*" >&2; exit 1; }
usage() {
    cat <<'EOF'
Usage: bash scripts/release.sh metadata|preflight|compile|build|package APP
Environment:
  KEELOCKER_RELEASE_OUTPUT    New absolute output directory (required except preflight)
  KEELOCKER_RELEASE_ARCHS     "arm64 x86_64" (default), arm64, or x86_64
  KEELOCKER_RELEASE_LABEL     Tag without v (defaults to first version in CHANGELOG.md)
  KEELOCKER_BUILD_NUMBER      Optional assertion against Xcode's CURRENT_PROJECT_VERSION
  KEELOCKER_DISTRIBUTION      adhoc (default) or developer-id
  KEELOCKER_SIGN_IDENTITY     Full Developer ID Application certificate name
  KEELOCKER_NOTARY_PROFILE    notarytool Keychain profile for developer-id
  KEELOCKER_RELEASE_SOURCE   Tagged checkout, defaults to this script's repository
compile stops after xcodebuild. build also packages. package copies an existing app.
Developer ID packaging uploads the signed DMG to Apple for notarization.
No mode publishes to GitHub. See docs/release.md.
EOF
}

case "$MODE" in
    help|-h|--help) usage; exit 0 ;;
    metadata|preflight|compile|build|package) ;;
    *) usage; exit 1 ;;
esac
project_setting() {
    awk -v key="$1" '$1 == key && $2 == "=" { sub(/;$/, "", $3); values[$3] = 1 }
        END { for (v in values) { value = v; count++ } if (count != 1) exit 1; print value }' \
        KeeLocker.xcodeproj/project.pbxproj
}
BUILD_NUMBER="$(project_setting CURRENT_PROJECT_VERSION)" || die "Inconsistent Xcode builds"
VERSION="$(project_setting MARKETING_VERSION)" || die "Inconsistent Xcode versions"
[[ "$BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]] || die "Build number must be a positive integer"
[[ "${KEELOCKER_BUILD_NUMBER-$BUILD_NUMBER}" == "$BUILD_NUMBER" ]] || die "Build differs from Xcode"
if [[ -n "${KEELOCKER_RELEASE_LABEL+x}" && -z "${RELEASE_TAG:-}" ]]; then
    LABEL="$KEELOCKER_RELEASE_LABEL"
else
    heading="$(awk '/^## [0-9]/ { print; exit }' CHANGELOG.md)"
    [[ "$heading" =~ ^##\ ([^,]+),\ build\ ([0-9]+)($|\ ) ]] || die "Missing changelog version"
    LABEL="${BASH_REMATCH[1]}"
    [[ "${BASH_REMATCH[2]}" == "$BUILD_NUMBER" ]] || die "Changelog build differs from Xcode; update it or set KEELOCKER_RELEASE_LABEL"
    if [[ -n "${RELEASE_TAG:-}" ]]; then
        [[ "${RELEASE_TAG#v}" == "$LABEL" && "${KEELOCKER_RELEASE_LABEL-$LABEL}" == "$LABEL" ]] ||
            die "Release tag differs from changelog"
    fi
fi
[[ "$LABEL" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.-]+)?$ ]] || die "Invalid release label"
[[ "${LABEL%%-*}" == "$VERSION" ]] || die "Release label differs from Xcode version"
UPDATE_CHANNEL=stable
[[ "$LABEL" != *-* ]] || UPDATE_CHANNEL=beta
if [[ "$MODE" == metadata ]]; then
    printf '%s\n' "$BUILD_NUMBER"
    exit 0
fi
case "$ARCHS" in
    arm64|x86_64|"arm64 x86_64") ;;
    *) die 'Architectures must be arm64, x86_64, or "arm64 x86_64"' ;;
esac
[[ "$(uname -s)" == Darwin ]] || die "macOS required"
for tool in xcodebuild codesign ditto lipo otool vtool plutil shasum file cmp git python3 hdiutil; do
    command -v "$tool" >/dev/null || die "Missing tool: $tool"
done
if [[ "$MODE" != package || "$SOURCE" == "$ROOT" ]]; then
    for tool in cargo rustc rustup; do
        command -v "$tool" >/dev/null || die "Missing tool: $tool"
    done
fi
if [[ "$MODE" != compile ]]; then
    python3 "$ROOT/scripts/distribution.py" preflight
fi

if [[ "$MODE" == preflight ]]; then
    sw_vers
    uname -m
    xcode-select -p
    /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$(xcode-select -p)/../Info.plist"
    rustc --version
    cargo --version
    rustup target list --installed
    echo "Requested candidate: $LABEL ($BUILD_NUMBER), architectures: $ARCHS"
    echo "Distribution: $KEELOCKER_DISTRIBUTION"
    exit 0
fi

[[ "$OUTPUT" == /* ]] || die "Set KEELOCKER_RELEASE_OUTPUT to a new absolute directory"
[[ ! -e "$OUTPUT" ]] || die "Output already exists; use a fresh directory"
if [[ "$MODE" != package ]]; then
    [[ $# == 1 ]] || die "$MODE takes no app path"
else
    [[ $# == 2 ]] || die "$MODE requires an app path"
    [[ "$2" == /* && -d "$2" && ! -L "$2" ]] || die "Supply an absolute app directory"
fi
mkdir "$OUTPUT"
sw_vers > "$OUTPUT/host.txt"
uname -m >> "$OUTPUT/host.txt"
git rev-parse HEAD > "$OUTPUT/source-revision.txt"
git status --short > "$OUTPUT/source-status.txt"
# The compile runner checks notices. The signing runner only reads tagged files.
if [[ "$MODE" != package || "$SOURCE" == "$ROOT" ]]; then
    rustc --version >> "$OUTPUT/host.txt"
    cargo --version >> "$OUTPUT/host.txt"
    python3 scripts/generate-notices.py --check > "$OUTPUT/notices-check.txt"
fi

if [[ "$MODE" != package ]]; then
    for arch in $ARCHS; do
        case "$arch" in
            arm64) target=aarch64-apple-darwin ;;
            x86_64) target=x86_64-apple-darwin ;;
        esac
        rustup target list --installed | grep -Fx "$target" >/dev/null || die "Install Rust target $target"
    done
    echo "Building Release; log: $OUTPUT/build.log"
    xcodebuild -project KeeLocker.xcodeproj -scheme KeeLocker -configuration Release \
        -destination 'generic/platform=macOS' -derivedDataPath "$OUTPUT/DerivedData" \
        "ARCHS=$ARCHS" ONLY_ACTIVE_ARCH=NO MACOSX_DEPLOYMENT_TARGET=14.0 \
        "KEELOCKER_UPDATE_CHANNEL=$UPDATE_CHANNEL" \
        CODE_SIGNING_ALLOWED=NO ENABLE_HARDENED_RUNTIME=YES build > "$OUTPUT/build.log" 2>&1
    SOURCE_APP="$OUTPUT/DerivedData/Build/Products/Release/KeeLocker.app"
    if [[ "$MODE" == compile ]]; then
        echo "Compiled only, not for distribution: $SOURCE_APP"
        exit 0
    fi
else
    SOURCE_APP="$2"
fi
APP="$OUTPUT/KeeLocker.app"
ditto "$SOURCE_APP" "$APP"
PLIST="$APP/Contents/Info.plist"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST"; }
[[ "$(plist CFBundleExecutable)" == KeeLocker ]] || die "Unexpected executable"
[[ "$(plist CFBundleIdentifier)" == com.keelocker.desktop ]] || die "Unexpected bundle ID"
[[ "$(plist CFBundleShortVersionString)" == "$VERSION" ]] || die "App version differs from label"
[[ "$(plist CFBundleVersion)" == "$BUILD_NUMBER" ]] || die "App build number differs"
[[ "$(plist KeeLockerDefaultUpdateChannel)" == "$UPDATE_CHANNEL" ]] || die "App update channel differs from label"
[[ "$(plist LSMinimumSystemVersion)" == 14.0 ]] || die "Unexpected minimum macOS"
plutil -p "$PLIST" > "$OUTPUT/info-plist.txt"
for notice in LICENSE THIRD_PARTY_NOTICES.md; do
    cmp "$SOURCE/$notice" "$APP/Contents/Resources/$notice" || die "Missing or stale bundled $notice"
done
find "$APP" -print > "$OUTPUT/bundle-files.txt"
EXECUTABLE="$APP/Contents/MacOS/KeeLocker"
HOST="$APP/Contents/Helpers/keelocker-browser-host"
[[ -f "$HOST" && ! -L "$HOST" && -x "$HOST" ]] || die "Missing browser native host"
cmp "$SOURCE/browser-extension/identity.json" "$APP/Contents/Resources/browser-identity.json" || die "Missing or stale browser identity"
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
[[ "$(plist SUPublicEDKey)" == "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$ROOT/KeeLocker/Updates/Info.plist")" ]] || die "Unexpected update public key"
[[ "$(plist SUFeedURL)" == "https://raw.githubusercontent.com/keelocker/keelocker/updates/appcast.xml" ]] || die "Unexpected update feed"
[[ "$(plist SURequireSignedFeed)" == true && "$(plist SUVerifyUpdateBeforeExtraction)" == true ]] || die "Unsigned updates must be rejected"
SPARKLE_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$FRAMEWORK/Resources/Info.plist")"
python3 - "$SOURCE" "$SPARKLE_VERSION" <<'PY'
import json
from pathlib import Path
import sys
root = Path(sys.argv[1])
resolved = json.loads((root / "KeeLocker.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved").read_text())
version = next(pin["state"]["version"] for pin in resolved["pins"] if pin["identity"] == "sparkle")
if version != sys.argv[2] or not (root / "licenses" / f"Sparkle-{version}.txt").is_file():
    sys.exit("Unexpected Sparkle version or missing license")
PY
# Admit only the pinned framework's reviewed binaries.
while IFS= read -r -d '' item; do
    description="$(file -b "$item")"
    if [[ "$description" == *Mach-O* && "$item" != "$EXECUTABLE" && "$item" != "$HOST" ]]; then
        case "$item" in
            "$FRAMEWORK/Versions/B/Sparkle"|"$FRAMEWORK/Versions/B/Autoupdate"|\
            "$FRAMEWORK/Versions/B/Updater.app/Contents/MacOS/Updater"|\
            "$FRAMEWORK/Versions/B/XPCServices/Downloader.xpc/Contents/MacOS/Downloader"|\
            "$FRAMEWORK/Versions/B/XPCServices/Installer.xpc/Contents/MacOS/Installer")
                for arch in $ARCHS; do lipo "$item" -verify_arch "$arch"; done
                dependencies="$(otool -L "$item")"
                while IFS= read -r dependency; do
                    case "$dependency" in
                        /System/Library/*|/usr/lib/*|@rpath/Sparkle.framework/Versions/B/Sparkle) ;;
                        *) die "Unexpected Sparkle dependency: $dependency" ;;
                    esac
                done < <(awk '/^\t/ { print $1 }' <<< "$dependencies")
                ;;
            *) die "Unexpected nested Mach-O code: $item" ;;
        esac
    fi
done < <(find "$APP" -type f -print0)
lipo -archs "$EXECUTABLE" > "$OUTPUT/architectures.txt"
read -r -a actual_archs < "$OUTPUT/architectures.txt"
read -r -a expected_archs <<< "$ARCHS"
[[ ${#actual_archs[@]} == ${#expected_archs[@]} ]] || die "Unexpected architecture count"
for arch in $ARCHS; do
    lipo "$EXECUTABLE" -verify_arch "$arch"
done
vtool -show-build "$EXECUTABLE" > "$OUTPUT/mach-o-build.txt"
min_versions="$(awk '$1 == "minos" { print $2 }' "$OUTPUT/mach-o-build.txt")"
[[ -n "$min_versions" ]] || die "No Mach-O deployment target found"
while IFS= read -r min_version; do
    [[ "$min_version" == 14.0 || "$min_version" == 14.0.0 ]] || die "Mach-O requires macOS $min_version"
done <<< "$min_versions"
otool -L "$EXECUTABLE" > "$OUTPUT/libraries.txt"
while IFS= read -r dependency; do
    case "$dependency" in
        /System/Library/*|/usr/lib/*|@rpath/Sparkle.framework/Versions/B/Sparkle) ;;
        *) die "Non-system dynamic dependency needs review: $dependency" ;;
    esac
done < <(awk '/^\t/ { print $1 }' "$OUTPUT/libraries.txt")

# The browser helper is built from our dependency-free Swift package.
# Check it independently before signing the enclosing application.
lipo -archs "$HOST" > "$OUTPUT/browser-host-architectures.txt"
read -r -a host_archs < "$OUTPUT/browser-host-architectures.txt"
[[ ${#host_archs[@]} == ${#expected_archs[@]} ]] || die "Unexpected browser host architecture count"
for arch in $ARCHS; do
    lipo "$HOST" -verify_arch "$arch"
done
vtool -show-build "$HOST" > "$OUTPUT/browser-host-build.txt"
host_min_versions="$(awk '$1 == "minos" { print $2 }' "$OUTPUT/browser-host-build.txt")"
[[ -n "$host_min_versions" ]] || die "No browser host deployment target found"
while IFS= read -r min_version; do
    [[ "$min_version" == 14.0 || "$min_version" == 14.0.0 ]] || die "Browser host requires macOS $min_version"
done <<< "$host_min_versions"
otool -L "$HOST" > "$OUTPUT/browser-host-libraries.txt"
while IFS= read -r dependency; do
    case "$dependency" in
        /System/Library/*|/usr/lib/*) ;;
        *) die "Non-system browser host dependency needs review: $dependency" ;;
    esac
done < <(awk '/^\t/ { print $1 }' "$OUTPUT/browser-host-libraries.txt")
python3 "$ROOT/scripts/distribution.py" sign-app "$APP" > "$OUTPUT/signature.txt"
ARCH_LABEL="${ARCHS// /-}"
if [[ "$ARCHS" == "arm64 x86_64" ]]; then ARCH_LABEL=universal; fi
DMG_NAME="KeeLocker-$LABEL-$ARCH_LABEL.dmg"
DMG="$OUTPUT/$DMG_NAME"
STAGING="$(mktemp -d "$OUTPUT/.dmg-stage.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
chmod 755 "$STAGING"
ditto "$APP" "$STAGING/KeeLocker.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "KeeLocker $LABEL" -srcfolder "$STAGING" \
    -format UDZO -fs HFS+ "$DMG" > "$OUTPUT/dmg-create.log" 2>&1
python3 "$ROOT/scripts/distribution.py" finish-dmg "$DMG"
hdiutil verify "$DMG" > "$OUTPUT/dmg-verify.log" 2>&1
(
    cd "$OUTPUT"
    shasum -a 256 "$DMG_NAME" > SHA256SUMS.txt
)
printf '%s\n' "Distribution: $KEELOCKER_DISTRIBUTION" "Candidate: $LABEL ($BUILD_NUMBER)" > "$OUTPUT/STATUS.txt"
echo "Created $DMG"
echo "Install: open the DMG and drag KeeLocker to Applications. See README.md for first launch."
