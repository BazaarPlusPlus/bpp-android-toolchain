#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
lock=$root/eng/toolchain.lock.json
pin() { jq -er "$1" "$lock"; }
repo=$(pin .coreclr.upstreamRepo)
commit=$(pin .coreclr.upstreamCommit)
rid=$(pin .coreclr.rid)
patches=$root/$(pin .coreclr.patchesDir)
mode=${1:---build}
case $mode in --build|--plan|--check-patches) ;; *) echo "Unknown mode: $mode" >&2; exit 2;; esac
[[ $commit =~ ^[0-9a-f]{40}$ && $rid == android-arm64 ]]
series=()
while IFS= read -r name || [[ -n $name ]]; do
    [[ $name =~ ^[0-9]{4}-[a-z0-9-]+\.patch$ && -s $patches/$name ]] || {
        echo "Invalid or missing patch: $name" >&2; exit 1;
    }
    series+=("$patches/$name")
done < "$patches/series"
# Numbered patches must be listed exactly once, in order.
diff -u <(printf '%s\n' "$patches"/*.patch) <(printf '%s\n' "${series[@]}")
printf '%s @ %s (%s)\n' "$repo" "$commit" "$rid"
printf 'apply %s\n' "${series[@]}"
args=(clr.runtime+clr.corelib+clr.packages+libs+host.native+packs.product
    -os android -arch arm64 -c Release -p:PublishReadyToRun=false
    "-p:SourceRevisionId=$commit" -p:PrimaryRuntimeFlavor=CoreCLR
    -p:DebugType=None -p:DebugSymbols=false -p:_BuildBundle=false)
printf './build.sh %s\n' "${args[*]}"
if [[ $mode == --plan ]]; then exit 0; fi
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
src=$work/runtime
git init -q "$src"
git -C "$src" remote add origin "$repo"
if [[ $mode == --check-patches ]]; then
    git -C "$src" config remote.origin.promisor true
    git -C "$src" config remote.origin.partialclonefilter blob:none
    git -C "$src" fetch --depth=1 --filter=blob:none origin "$commit"
    {
        awk '/^--- a\// { print "/" substr($2,3) }' "${series[@]}"
        printf '/src/coreclr/inc/%s\n' jiteeversionguid.h readytorun.h
    } | git -C "$src" sparse-checkout set --no-cone --stdin
else
    git -C "$src" fetch --depth=1 origin "$commit"
fi
git -C "$src" checkout -q --detach "$commit"
bash "$root/runtime/coreclr/check-abi.sh" "$src"
for patch in "${series[@]}"; do
    git -C "$src" apply --check "$patch"
    git -C "$src" apply "$patch"
done
if [[ $mode == --check-patches ]]; then exit 0; fi
export ANDROID_SDK_ROOT=${ANDROID_SDK_ROOT:-${ANDROID_HOME:?}}
export ANDROID_NDK_ROOT=${ANDROID_NDK_ROOT:-$ANDROID_SDK_ROOT/ndk/$(pin .android.AndroidNdkRevision)}
(cd "$src" && ./build.sh "${args[@]}" "-p:RestoreConfigFile=$src/NuGet.config")
packages=("$src"/artifacts/packages/Release/Shipping/Microsoft.NETCore.App.Runtime."$rid".*.nupkg)
[[ ${#packages[@]} == 1 && -f ${packages[0]} ]]
scripts=$root/src/LemonLoader/scripts
pack=$work/pack
out=$root/artifacts/coreclr
pwsh -File "$scripts/build/prepare-runtime-pack.ps1" -RuntimeProfile android \
    -Nupkg "${packages[0]}" -ExpectedSha256 "$(sha256sum "${packages[0]}" | cut -d' ' -f1)" \
    -RuntimeSourceRoot "$src" -Destination "$pack" -LinuxAndroidSdkRoot "$ANDROID_SDK_ROOT" -LinuxJavaHome "$JAVA_HOME"
bash "$scripts/test/inspect-runtime-native.sh" "$pack" "$rid" "$src"
dex=$pack/native/lemonloader-coreclr-crypto.dex
[[ $(head -c 4 "$dex") == dex && $(wc -c < "$dex") -ge 112 ]]
pwsh -File "$scripts/build/package-runtime.ps1" -RuntimeProfile android -RuntimePackRoot "$pack" -OutputRoot "$out"
cp "$dex" "$out/"
(cd "$out" && sha256sum lemonloader-coreclr-crypto.dex >lemonloader-coreclr-crypto.dex.sha256 && sha256sum -c ./*.sha256)
