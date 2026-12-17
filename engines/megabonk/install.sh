#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "$*" >&2; exit 1; }
case "${1:-}" in install|remove|status) ;; *) fail "Usage: bash engines/megabonk/install.sh install|remove|status";; esac
base="$HOME/Library/Application Support/Vintide"
export VINTIDE_HOME="${VINTIDE_HOME:-$base/AlloyPreview/Bottles}"
export VINTIDE_WINE="${VINTIDE_WINE:-$base/Runtimes/alloy-dxmt-dx12-3.0.1-cx26.3-1/wine/bin/wine}"
export WINEDEBUG=-all
space="$VINTIDE_HOME/Steam"
[[ -f "$space/.vintide" && ! -L "$space" && ! -e "$space/.vintide-genshin" &&
   "$(cat "$space/.vintide-engine")" == Alloy ]] || fail "Select an Alloy Steam space."
dir="$space/drive_c/Program Files (x86)/Steam/steamapps/common/Megabonk"
[[ -f "$dir/Megabonk.exe" && "$(cd "$dir" && pwd -P)" == "$(cd "$space" && pwd -P)/${dir#"$space/"}" ]] || fail "Missing or redirected Megabonk folder."
dll="$dir/d3d11.dll"
receipt="$space/.vintide-megabonk"
[[ ! -L "$dll" && ! -L "$receipt" ]] || fail "Refusing symbolic links."
cli=target/release/vintide
[[ -x "$cli" && -x "$VINTIDE_WINE" ]] || fail "Build Vintide and install Alloy first."
key='HKCU\Software\Wine\AppDefaults\Megabonk.exe\DllOverrides'
reg() { "$cli" exec Steam reg "$@"; }
reg query 'HKCU\Software' >/dev/null
current=$(reg query "$key" /v d3d11 2>/dev/null | tr -d '\r' ) || current=""
hash() { shasum -a 256 "$1" | cut -d' ' -f1; }
if [[ -e "$receipt" ]]; then
    [[ -f "$dll" && "$(hash "$dll")" == "$(cat "$receipt")" &&
       "$current" =~ REG_SZ[[:space:]]+native,builtin$ ]] || fail "Megabonk configuration changed. Leaving files untouched."
    if [[ "$1" == remove ]]; then
        reg delete "$key" /v d3d11 /f
        rm "$dll" "$receipt"
        echo "Restored Megabonk defaults."
    else
        echo "Megabonk DX12 helper installed."
    fi
elif [[ "$1" == install ]]; then
    [[ ! -e "$dll" && -z "$current" ]] || fail "Existing D3D11 configuration. Leaving it untouched."
    bash engines/megabonk/build.sh
    set -C
    hash target/megabonk/d3d11.dll > "$receipt"
    trap 'rm -f "$receipt"' EXIT
    cat target/megabonk/d3d11.dll > "$dll"
    trap 'rm -f "$receipt" "$dll"' EXIT
    reg add "$key" /v d3d11 /t REG_SZ /d native,builtin /f
    trap - EXIT
    echo "Megabonk DX12 helper installed."
else
    echo "No Megabonk DX12 receipt."
fi
