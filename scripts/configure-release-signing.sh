#!/bin/bash
set -euo pipefail

if [[ -z "${EDGE_PIP_SIGNING_P12:-}${EDGE_PIP_SIGNING_PASSWORD:-}${EDGE_PIP_NOTARY_APPLE_ID:-}${EDGE_PIP_NOTARY_PASSWORD:-}${EDGE_PIP_NOTARY_TEAM_ID:-}" ]]; then
    exit 0
fi
: "${EDGE_PIP_SIGNING_P12:?}" "${EDGE_PIP_SIGNING_PASSWORD:?}" "${EDGE_PIP_NOTARY_APPLE_ID:?}"
: "${EDGE_PIP_NOTARY_PASSWORD:?}" "${EDGE_PIP_NOTARY_TEAM_ID:?}" "${RUNNER_TEMP:?}" "${GITHUB_ENV:?}"

umask 077
certificate="$(mktemp "$RUNNER_TEMP/edge-pip-cert.XXXXXX")"
trap 'rm -f "$certificate"' EXIT
keychain="$RUNNER_TEMP/edge-pip-release.keychain-db"
password="$(openssl rand -hex 24)"
printf '%s' "$EDGE_PIP_SIGNING_P12" | base64 -D > "$certificate"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 7200 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security list-keychains -d user -s "$keychain"
security import "$certificate" -k "$keychain" -P "$EDGE_PIP_SIGNING_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain"
identity="$(security find-identity -v -p codesigning "$keychain" | awk '/"Developer ID Application:/{print $2}')"
[[ "$identity" =~ ^[0-9A-Fa-f]{40}$ ]] || { echo 'Expected one Developer ID Application identity.' >&2; exit 1; }

xcrun notarytool store-credentials edge-pip-release --keychain "$keychain" \
    --apple-id "$EDGE_PIP_NOTARY_APPLE_ID" --password "$EDGE_PIP_NOTARY_PASSWORD" --team-id "$EDGE_PIP_NOTARY_TEAM_ID"
{
    printf 'EDGE_PIP_DEVELOPER_ID_SHA1=%s\n' "$identity"
    printf 'EDGE_PIP_NOTARY_KEYCHAIN=%s\n' "$keychain"
} >> "$GITHUB_ENV"
