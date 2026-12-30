#!/usr/bin/env bash
# Turn the packages of a finished runtime build into the pack that the Loader downloads.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
src=$(cd "${1:?runtime checkout}" && pwd)
rid=$(jq -er .coreclr.rid "$root/eng/toolchain.lock.json")
packages=()
for package in "$src"/artifacts/packages/Release/Shipping/Microsoft.NETCore.App.Runtime."$rid".*.nupkg; do
    # A build without a stable version also writes a symbol package.
    [[ ! -f $package || $package == *.symbols.nupkg ]] || packages+=("$package")
done
if [[ ${#packages[@]} != 1 ]]; then
    echo "Expected one runtime package, found ${#packages[@]}: ${packages[*]-}" >&2
    exit 1
fi
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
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
