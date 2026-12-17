#!/bin/sh
# Use the exact same pinned release and checksum for Make and CMake.
set -eu
version=5.3.0
checksum=e7f9621e480646c434150e1fbe3a9410f4ec4b04ffe54791e0678326b741b918
url="https://codeload.github.com/jrouwe/JoltPhysics/tar.gz/refs/tags/v$version"
directory="JoltPhysics-$version"
archive="JoltPhysics-v$version.tar.gz"
mkdir -p "$1"
cd "$1"
if [ ! -f "$archive" ]; then
    temporary=$(mktemp "$archive.XXXXXXXX")
    trap 'rm -f "$temporary"' EXIT
    curl --fail --location --silent --show-error --retry 2 --proto '=https' "$url" -o "$temporary"
else
    temporary=$archive
fi
if command -v sha256sum >/dev/null 2>&1; then
    echo "$checksum  $temporary" | sha256sum -c -
else
    echo "$checksum  $temporary" | shasum -a 256 -c -
fi
if [ "$temporary" != "$archive" ]; then
    mv "$temporary" "$archive"
fi
tar -xzf "$archive" "$directory/Jolt" "$directory/LICENSE"
touch "$directory/.verified"
