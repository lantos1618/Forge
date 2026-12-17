#!/bin/zsh
set -eu
cd "$(dirname "$0")"
target="Valve Lab.app/Contents"
cache="${TMPDIR:-/tmp}/valvelab-modules"
mkdir -p "$cache"
# Compile before modifying an existing installation.
staging="$(mktemp -d "${TMPDIR:-/tmp}/valvelab-build.XXXXXXXX")"
ui="$(./build-ui.command)"
uiModules="$ui"
if [[ -d "$ui/Modules" ]]; then uiModules="$ui/Modules"; fi
xcrun swiftc -I "$uiModules" -L "$ui" -lOneShotUI -Xlinker -dead_strip -O -whole-module-optimization -num-threads 2 -j 2 -swift-version 5 -module-cache-path "$cache" Source/*.swift -o "$staging/ValveLab"
mkdir -p "$target/MacOS" "$target/Resources/Examples"
mkdir -p "$target/Resources/TypeScript"
cp -R TypeScript/ "$target/Resources/TypeScript/"
cp -R "$ui/OneShotUI_OneShotUI.bundle" "$target/Resources/"
cp Examples/*.ts "$target/Resources/Examples/"
cp Source/Flow.metal Assets/ValveLab.icns "$target/Resources/"
cp Source/Info.plist "$target/"
mv -f "$staging/ValveLab" "$target/MacOS/ValveLab"
rmdir "$staging"
codesign --force --sign - "Valve Lab.app"
codesign --verify --strict "Valve Lab.app"
