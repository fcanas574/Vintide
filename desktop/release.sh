#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=target/build.noindex/Vintide.app
info="$app/Contents/Info.plist"
field() { plutil -extract "$1" raw "$info"; }
id=$(field CFBundleIdentifier)
version=$(field CFBundleShortVersionString)
build=$(field CFBundleVersion)
test "$(uname -m)" = arm64
cmp "$info" desktop/Info.plist
codesign --verify --deep --strict "$app"
test "$(target/sparkle/bin/generate_keys --account "$id" -p)" = "$(field SUPublicEDKey)"
archive="Vintide-$version-macOS-arm64.zip"
sign() { target/sparkle/bin/sign_update --account "$id" "$@"; }
ditto -c -k --keepParent --norsrc "$app" "target/$archive"
signature=$(sign -p "target/$archive")
cat > target/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel>
  <title>Vintide</title>
  <sparkle:bundleIdentifier>$id</sparkle:bundleIdentifier>
  <item>
    <title>Vintide $version</title>
    <sparkle:version>$build</sparkle:version>
    <sparkle:shortVersionString>$version</sparkle:shortVersionString>
    <sparkle:minimumSystemVersion>$(field LSMinimumSystemVersion)</sparkle:minimumSystemVersion>
    <enclosure url="https://github.com/fcanas574/Vintide/releases/download/v$version/$archive"
      type="application/octet-stream" length="$(stat -f%z "target/$archive")" sparkle:edSignature="$signature" />
  </item>
</channel>
</rss>
XML
sign target/appcast.xml
swift tests/VerifyUpdate.swift
shasum -a 256 "target/$archive" target/appcast.xml
