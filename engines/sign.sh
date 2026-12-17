#!/bin/bash
# Run manually after reviewing the package and testing it on Apple silicon.
set -euo pipefail
cd "$(dirname "$0")/.."
id=$(plutil -extract CFBundleIdentifier raw desktop/Info.plist)
test "$(target/sparkle/bin/generate_keys --account "$id" -p)" = "$(plutil -extract SUPublicEDKey raw desktop/Info.plist)"
signature=$(target/sparkle/bin/sign_update --account "$id" -p engines/alloy.json)
printf '%s\n' "$signature" > engines/alloy.sig
