#!/bin/bash
# Only for an ephemeral GitHub-hosted runner. Never run on a maintainer's Mac.
set +x
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${KEELOCKER_DISTRIBUTION:-}" == developer-id ]] || exit 1
: "${RUNNER_TEMP:?}" "${KEELOCKER_SIGN_IDENTITY:?}" "${1:?Missing compiled app}"
: "${DEVELOPER_ID_P12_BASE64:?}" "${DEVELOPER_ID_P12_PASSWORD:?}"
: "${NOTARY_KEY_BASE64:?}" "${NOTARY_KEY_ID:?}" "${NOTARY_ISSUER_ID:?}"
export -n DEVELOPER_ID_P12_BASE64 DEVELOPER_ID_P12_PASSWORD NOTARY_KEY_BASE64 NOTARY_KEY_ID NOTARY_ISSUER_ID
umask 077
private="$(mktemp -d "$RUNNER_TEMP/keelocker-signing.XXXXXX")"
export KEELOCKER_SIGN_KEYCHAIN="$private/signing.keychain-db"
export KEELOCKER_NOTARY_PROFILE=keelocker-release
cleanup() {
    security delete-keychain "$KEELOCKER_SIGN_KEYCHAIN" || true
    rm -rf "$private"
}
trap cleanup EXIT
password="$(openssl rand -hex 32)"
security create-keychain -p "$password" "$KEELOCKER_SIGN_KEYCHAIN"
security set-keychain-settings -lut 7200 "$KEELOCKER_SIGN_KEYCHAIN"
security unlock-keychain -p "$password" "$KEELOCKER_SIGN_KEYCHAIN"
printf '%s' "$DEVELOPER_ID_P12_BASE64" | base64 -D > "$private/signing.p12"
security import "$private/signing.p12" -k "$KEELOCKER_SIGN_KEYCHAIN" \
    -P "$DEVELOPER_ID_P12_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" \
    "$KEELOCKER_SIGN_KEYCHAIN" > /dev/null
printf '%s' "$NOTARY_KEY_BASE64" | base64 -D > "$private/notary.p8"
xcrun notarytool store-credentials "$KEELOCKER_NOTARY_PROFILE" --keychain "$KEELOCKER_SIGN_KEYCHAIN" \
    --key "$private/notary.p8" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID" --validate
rm -f "$private/signing.p12" "$private/notary.p8"
unset password DEVELOPER_ID_P12_BASE64 DEVELOPER_ID_P12_PASSWORD NOTARY_KEY_BASE64 NOTARY_KEY_ID NOTARY_ISSUER_ID
umask 022
exec_release="$(dirname "$0")/release.sh"
bash "$exec_release" package "$1"
