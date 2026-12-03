#!/usr/bin/env bash

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
sdk_version="${1:?Expected the Notifly iOS SDK version}"
framework=NotiflyCore.xcframework
if [[ -f "$framework/Info.plist" ]]; then
  exit 0
fi

# The release workflow writes the Core version and checksum used by SwiftPM.
core_version="$(sed -nE 's/^let releasedCoreVersion = "([^"]+)"$/\1/p' Package.swift)"
checksum="$(sed -nE 's/^let releasedCoreChecksum = "([0-9a-f]{64})"$/\1/p' Package.swift)"
if [[ "$core_version" != "$sdk_version" || -z "$checksum" ]]; then
  echo "No pinned NotiflyCore archive for notifly_sdk $sdk_version. Install from a published release tag." >&2
  exit 1
fi

archive="$(mktemp)"
trap 'rm -f "$archive"' EXIT
curl --fail --location --silent --show-error --retry 3 \
  --proto '=https' --proto-redir '=https' \
  --output "$archive" \
  "https://github.com/team-michael/notifly-ios-sdk/releases/download/$core_version/$framework.zip"
printf '%s  %s\n' "$checksum" "$archive" | shasum -a 256 --check
unzip -q "$archive" "$framework/*"
