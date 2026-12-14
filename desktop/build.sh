#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
cargo build --release --locked
cargo build --manifest-path desktop/sophon/Cargo.toml --target-dir target --release --locked
bundle="${VINTIDE_APP_OUTPUT:-target/build.noindex/Vintide.app}"
contents="$bundle/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
bash desktop/sparkle.sh
mkdir -p "$contents/Frameworks"
ditto target/sparkle/Sparkle.framework "$contents/Frameworks/Sparkle.framework"
cp target/sparkle/LICENSE "$contents/Resources/Sparkle-LICENSE.txt"
cp desktop/Info.plist "$contents/"
cp target/release/vintide target/release/vintide-sophon assets/logo.svg "$contents/Resources/"
cp -R desktop/Resources/*.lproj "$contents/Resources/"
mkdir -p target/Vintide.iconset
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [ "$scale" = 2 ]; then suffix="@2x"; fi
        pixels=$((size * scale))
        sips -s format png -z "$pixels" "$pixels" assets/logo.svg \
            --out "target/Vintide.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
    done
done
iconutil -c icns target/Vintide.iconset -o "$contents/Resources/Vintide.icns"
swiftc -parse-as-library -O -target "$(uname -m)-apple-macosx13.0" -F target/sparkle -framework Sparkle \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks desktop/*.swift -o "$contents/MacOS/Vintide"
codesign --force --sign - "$bundle"
codesign --verify --deep --strict "$bundle"
echo "Built $bundle"
