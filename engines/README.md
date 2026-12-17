# Reviewing an Alloy release

The scheduled workflow reads upstream metadata without running downloads or
accessing signing keys. A mismatch fails the check for maintainer review.
Only the Alloy channel uses this process.

1. Review the upstream release notes, source changes, license notices and archive
   layout. Confirm the published SHA-256 independently. Check the minimum macOS
   versions of Wine, the support libraries and winemetal.so with otool.
2. Test the unpacked engine on Apple silicon. Build Vintide and run
   `bash tests/alloy-smoke.sh /absolute/path/to/wine/bin/wine` with Rust and
   Xcode command line tools installed. Confirm the exact DX11 color and DX12
   fence value. Test Steam, Epic, and a real game in a disposable space.
3. Update alloy.json with a new upstream package ID, archive byte count, SHA-256
   and OS requirements. Increment revision even when upstream reuses the version
   number. Never reuse an ID. Keep schema 1 compatible with the existing layout.
4. Run `bash engines/sign.sh` locally with the Vintide Sparkle key. The script
   signs the exact JSON bytes. Run the catalog tests, then review and publish
   alloy.json and alloy.sig together on main. No app release is required.
5. Check the update on a Mac with an earlier version. Verify active games retain
   their version, pinned spaces stay pinned and manual rollback works.

The first install uses the package pinned in the app. Subsequent checks retrieve
both files from the main branch and verify the signature with the app's embedded
public key. A missing file or invalid signature leaves the previous engine in place.
The channel is independent of the upstream latest tag and the app's Sparkle feed.
