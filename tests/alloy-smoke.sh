#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export VINTIDE_WINE="${1:-$HOME/Library/Application Support/Vintide/Runtimes/alloy-dxmt-dx12-3.0.1-cx26.3-1/wine/bin/wine}"
export WINEDLLOVERRIDES="mscoree,mshtml=" WINEDEBUG=-all
cli="$PWD/target/build.noindex/Vintide.app/Contents/Resources/vintide"
work=$(mktemp -d "$PWD/target/alloy-smoke.XXXXXXXX")
export VINTIDE_HOME="$work/Spaces"
trap 'rm -rf "$work"' EXIT
cp tests/AlloyProbe.c "$work/probe.c"
cd "$work"
printf 'LIBRARY kernel32.dll\nEXPORTS\nLoadLibraryA\nGetProcAddress\nGetStdHandle\nWriteFile\nExitProcess\nSleep\n' > kernel32.def
lld="$(rustc --print sysroot)/lib/rustlib/aarch64-apple-darwin/bin/gcc-ld/lld-link"
"$lld" /lib /def:kernel32.def /machine:x64 /out:kernel32.lib
clang -target x86_64-pc-windows-msvc -ffreestanding -O1 -c probe.c -o probe.obj
"$lld" /entry:mainCRTStartup /subsystem:console /nodefaultlib probe.obj kernel32.lib /out:probe.exe
"$cli" doctor
"$cli" create Alloy
"$cli" run Alloy "$work/probe.exe"

# Exercise Unity's auxiliary device request separately from stock Alloy.
(cd ../.. && bash engines/megabonk/build.sh)
cp ../megabonk/d3d11.dll .
clang -target x86_64-pc-windows-msvc -ffreestanding -DMEGABONK -O1 -c probe.c -o unity.obj
"$lld" /entry:mainCRTStartup /subsystem:console /nodefaultlib unity.obj kernel32.lib /out:unity.exe
WINEDLLOVERRIDES="mscoree,mshtml=;d3d11=n,b" "$cli" run Alloy "$work/unity.exe"
