#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out="$PWD/target/megabonk"
mkdir -p "$out"
lld="$(rustc --print sysroot)/lib/rustlib/$(rustc -vV | awk '/^host:/{print $2}')/bin/gcc-ld/lld-link"
printf 'LIBRARY kernel32.dll\nEXPORTS\nLoadLibraryA\nGetProcAddress\n' > "$out/kernel32.def"
"$lld" /lib /def:"$out/kernel32.def" /machine:x64 /out:"$out/kernel32.lib"
clang -target x86_64-pc-windows-msvc -ffreestanding -Wall -Werror -O2 -c engines/megabonk/device.c -o "$out/device.obj"
"$lld" /dll /noentry /nodefaultlib /timestamp:0 "$out/device.obj" "$out/kernel32.lib" /out:"$out/d3d11.dll" \
    /export:D3D11CoreCreateDevice,@18 /export:D3D11CreateDevice,@22 \
    /export:D3D11CreateDeviceAndSwapChain,@23 /export:D3D11On12CreateDevice,@24
