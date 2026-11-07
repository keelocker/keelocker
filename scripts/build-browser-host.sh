#!/bin/bash
set -euo pipefail

root="${SRCROOT:?Run as an Xcode build phase}"
output="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}"
work="${DERIVED_FILE_DIR}/browser-host"
mkdir -p "$work" "$output/Helpers" "$output/Resources"
libraries=()
for architecture in ${ARCHS}; do
    arguments=(--package-path "$root/packages/browser-bridge" --scratch-path "$work/$architecture" --configuration release --arch "$architecture" --disable-sandbox --product keelocker-browser-host)
    swift build "${arguments[@]}"
    binaries="$(swift build "${arguments[@]}" --show-bin-path)"
    libraries+=("$binaries/keelocker-browser-host")
done
lipo -create "${libraries[@]}" -output "$output/Helpers/keelocker-browser-host"
chmod 755 "$output/Helpers/keelocker-browser-host"
codesign --force --sign - --options runtime --timestamp=none "$output/Helpers/keelocker-browser-host"
cp "$root/browser-extension/identity.json" "$output/Resources/browser-identity.json"
