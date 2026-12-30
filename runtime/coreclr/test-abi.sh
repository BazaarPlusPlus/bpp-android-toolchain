#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
detour=src/MonoMod/MonoMod.Common/RuntimeDetour
inc=$tmp/checkout/src/coreclr/inc
cs=$tmp/$detour/Platforms/Runtime/DetourRuntimeNET110Platform.cs
layout=$tmp/$detour/Native/jit-info-layout.h
mkdir -p "$tmp/runtime/coreclr" "$tmp/eng" "$inc" "$(dirname "$cs")" "$(dirname "$layout")"
cp "$root/runtime/coreclr/check-abi.sh" "$tmp/runtime/coreclr/"
good=1b2c3d4e-5f60-7182-93a4-b5c6d7e8f90a
other=1b2c3d4e-5f60-7182-93a4-b5c6d7e8f90b
reset() {
    # The runtime header starts with a commented example, and all versions differ.
    cat >"$inc/jiteeversionguid.h" <<END
//   constexpr GUID JITEEVersionIdentifier = { /* $other */
//       0x1b2c3d4e,
//       {0x93, 0xa4, 0xb5, 0xc6, 0xd7, 0xe8, 0xf9, 0x0b}
//   };
constexpr GUID JITEEVersionIdentifier = { /* $other */
    0x1b2c3d4e,
    0x5f60,
    0x7182,
    {0x93, 0xa4, 0xb5, 0xc6, 0xD7, 0xe8, 0xf9, 0x0a}
};
END
    printf '%s\n' '// See READYTORUN_MAJOR_VERSION 99' '#define READYTORUN_MAJOR_VERSION 43' \
        '#define MINIMUM_READYTORUN_MAJOR_VERSION 41' >"$inc/readytorun.h"
    echo "Guid(\"$good\")" >"$cs"
    echo "// GUID $good." >"$layout"
    image 42
}
image() { echo "{\"readyToRun\":{\"imageMajorVersion\":$1}}" >"$tmp/eng/toolchain.lock.json"; }
check() { bash "$tmp/runtime/coreclr/check-abi.sh" "$tmp/checkout"; }
reject() {
    if check >"$tmp/out" 2>&1; then echo "Accepted: $1" >&2; exit 1; fi
    grep -qF "$1" "$tmp/out" || { cat "$tmp/out" >&2; exit 1; }
    reset
}
reset
[[ $(check) == "JIT-EE $good, ReadyToRun 42" ]]
image 41 && check >/dev/null
image 43 && check >/dev/null
image 40 && reject 'the runtime reads 41 to 43'
image 44 && reject 'the runtime reads 41 to 43'
echo "Guid(\"$other\")" >"$cs" && reject "DetourRuntimeNET110Platform.cs supports JIT-EE GUID $other"
echo "// GUID $other." >"$layout" && reject "jit-info-layout.h supports JIT-EE GUID $other"
: >"$layout" && reject 'jit-info-layout.h supports JIT-EE GUID ;'
: >"$inc/jiteeversionguid.h" && reject 'Could not read the JIT-EE GUID'
: >"$inc/readytorun.h" && reject 'Could not read the ReadyToRun version'
echo 'PASS runtime ABI check'
