#!/usr/bin/env bash
# Check that a dotnet/runtime checkout matches the MonoMod JIT hook and the ReadyToRun
# images. The runtime reports neither mismatch: hooks crash later and images are ignored.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
inc=${1:?runtime checkout}/src/coreclr/inc
detour=$root/src/MonoMod/MonoMod.Common/RuntimeDetour
guid='[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}'
fail() { echo "$1" >&2; exit 1; }

# Read the value itself; the comment beside it is not checked by the compiler.
runtime=$(sed -n '/^constexpr GUID JITEEVersionIdentifier/,/};/p' "$inc/jiteeversionguid.h" |
    grep -oE '0x[0-9a-fA-F]+' | tr -d '\n' | sed 's/0x//g' | tr 'A-F' 'a-f' |
    sed -E 's/^(.{8})(.{4})(.{4})(.{4})(.{12})$/\1-\2-\3-\4-\5/' || true)
[[ $runtime =~ ^$guid$ ]] || fail 'Could not read the JIT-EE GUID of the runtime.'
for file in Platforms/Runtime/DetourRuntimeNET110Platform.cs Native/jit-info-layout.h; do
    supported=$(grep -oE "$guid" "$detour/$file" || true)
    [[ $supported == "$runtime" ]] || fail "$file supports JIT-EE GUID $supported; the runtime has $runtime."
done

define() { awk -v name="$1" '$1 == "#define" && $2 == name { print $3 }' "$inc/readytorun.h"; }
image=$(jq -er .readyToRun.imageMajorVersion "$root/eng/toolchain.lock.json")
minimum=$(define MINIMUM_READYTORUN_MAJOR_VERSION)
maximum=$(define READYTORUN_MAJOR_VERSION)
[[ $minimum =~ ^[0-9]+$ && $maximum =~ ^[0-9]+$ ]] || fail 'Could not read the ReadyToRun version of the runtime.'
(( image >= minimum && image <= maximum )) ||
    fail "ReadyToRun images have version $image; the runtime reads $minimum to $maximum."
echo "JIT-EE $runtime, ReadyToRun $image"
