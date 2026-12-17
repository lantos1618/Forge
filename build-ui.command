#!/bin/zsh
set -eu
cd "$(dirname "$0")"
root="$PWD/Vendor/OneShotUI"
cache="${TMPDIR:-/tmp}/valvelab-oneshot-$(printf %s "$root" | shasum | cut -c1-12)"
args=(--package-path "$root" --scratch-path "$cache" --configuration release --jobs 3)
xcrun swift build "$args[@]" --product OneShotUI -Xswiftc -num-threads -Xswiftc 3 >&2
xcrun swift build "$args[@]" --show-bin-path
