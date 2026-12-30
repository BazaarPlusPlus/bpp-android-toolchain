#!/usr/bin/env bash
set -euo pipefail
repository=$(cd "$(dirname "$0")/../.." && pwd)
host=linux-x86_64
if [[ $(uname) == Darwin ]]; then host=darwin-x86_64; fi
tools="${ANDROID_NDK_ROOT:?}/toolchains/llvm/prebuilt/$host/bin"
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
mkdir -p "$fixture/source" "$fixture/pack/native"
printf '%s\n' 'const char *diagnostic_file = __FILE__;' \
    'const char *source_url = "https://github.com/dotnet/runtime";' > "$fixture/source/probe.c"
cp "$fixture/source/probe.c" "$fixture/source/probe.cpp"
inspect="$repository/scripts/test/inspect-runtime-native.sh"
for language in c cpp; do
    compiler="$tools/clang"
    [[ $language != cpp ]] || compiler="$tools/clang++"
    args=(--target=aarch64-linux-android26 -shared -nostdlib -Wl,-z,max-page-size=16384
        "$fixture/source/probe.$language" -o "$fixture/pack/native/libprobe.so")
    "$compiler" "${args[@]}"
    if bash "$inspect" "$fixture/pack" android-arm64 "$fixture" > "$fixture/rejected.log" 2>&1; then
        echo 'Unmapped compiler diagnostic path was accepted' >&2
        exit 1
    fi
    grep -q 'Build source/output path detected' "$fixture/rejected.log"
    "$compiler" "-ffile-prefix-map=$fixture/source=/src/runtime" "${args[@]}"
    grep -aFq "/src/runtime/probe.$language" "$fixture/pack/native/libprobe.so"
    bash "$inspect" "$fixture/pack" android-arm64 "$fixture"
done
echo 'PASS C/C++ diagnostic paths rejected before mapping and retained under stable prefixes after mapping.'
