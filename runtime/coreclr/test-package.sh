#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/runtime/coreclr" "$tmp/eng" "$tmp/bin"
cp "$root/runtime/coreclr/package-coreclr.sh" "$tmp/runtime/coreclr/"
echo '{"coreclr":{"rid":"android-arm64"}}' >"$tmp/eng/toolchain.lock.json"
shipping=$tmp/checkout/artifacts/packages/Release/Shipping
mkdir -p "$shipping"
# The first PowerShell step receives the selected package.
printf '#!/bin/sh\necho "$*"\nexit 9\n' >"$tmp/bin/pwsh"
chmod +x "$tmp/bin/pwsh"
run() {
    status=0
    PATH=$tmp/bin:$PATH ANDROID_SDK_ROOT=/sdk JAVA_HOME=/jdk \
        bash "$tmp/runtime/coreclr/package-coreclr.sh" "$tmp/checkout" >"$tmp/out" 2>&1 || status=$?
}
expect() {
    run
    [[ $status == "$1" ]] && grep -qF -- "$2" "$tmp/out" || { echo "exit $status" >&2; cat "$tmp/out" >&2; exit 1; }
}
name=$shipping/Microsoft.NETCore.App.Runtime.android-arm64.17.4.9
echo other >"$shipping/Microsoft.NETCore.App.Ref.17.4.9.nupkg"
expect 1 'Expected one runtime package, found 0'
echo symbols >"$name-dev.symbols.nupkg"
expect 1 'Expected one runtime package, found 0'
echo runtime >"$name-dev.nupkg"
expect 9 "-Nupkg $name-dev.nupkg -ExpectedSha256 $(printf 'runtime\n' | sha256sum | cut -d' ' -f1)"
echo stale >"$name.nupkg"
expect 1 'Expected one runtime package, found 2'
# Packaging must not wait for standard input, which stays open in some shells.
mkfifo "$tmp/open"
exec 3<>"$tmp/open"
status=0
timeout 20 pwsh -NoProfile -File "$root/src/LemonLoader/scripts/build/package-runtime.ps1" \
    -RuntimeProfile android -RuntimePackRoot "$tmp/missing" -OutputRoot "$tmp/packed" <&3 >"$tmp/out" 2>&1 || status=$?
[[ $status == 1 ]] && grep -qF runtime-provenance.json "$tmp/out" || { echo "exit $status" >&2; cat "$tmp/out" >&2; exit 1; }
echo 'PASS runtime package selection and packaging with open standard input'
