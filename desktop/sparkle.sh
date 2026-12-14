#!/bin/bash
set -euo pipefail
# Invoked from the repository root. Keep the tools at a stable path for Keychain.
mkdir -p target
archive=target/Sparkle-2.11.0.tar.xz
digest=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
if [ ! -f "$archive" ]; then
    curl -fsSL --retry 3 "https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-2.11.0.tar.xz" -o "$archive.tmp"
    mv "$archive.tmp" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 -c -
mkdir -p target/sparkle
tar -xf "$archive" -C target/sparkle ./Sparkle.framework ./bin ./LICENSE
codesign --verify --deep --strict target/sparkle/Sparkle.framework
