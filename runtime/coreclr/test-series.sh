#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/runtime" "$tmp/eng"
cp -R "$root/runtime/coreclr" "$tmp/runtime/"
cp "$root/eng/toolchain.lock.json" "$tmp/eng/"
cd "$tmp/runtime/coreclr"
./build-coreclr.sh --plan
first=0001-android-crypto-classloader.patch
second=0002-android-diagnostic-prefix-map.patch
reject() {
    printf '%s\n' "$@" >patches/series
    if ./build-coreclr.sh --plan >/dev/null 2>&1; then echo "Accepted invalid series: $*" >&2; exit 1; fi
}
reject "$second" "$first"
reject "$first"
reject "$first" "$first" "$second"
reject "$first" 0002-missing.patch
rm "patches/$second"
reject "$first" "$second"
