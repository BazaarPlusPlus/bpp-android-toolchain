#!/usr/bin/env bash
set -euo pipefail
root=$(realpath -m "${1:?output directory}")
test ! -e "$root"
mkdir -p "$root/source"
version=3.5.9
archive="$root/openssl-$version.tar.gz"
curl --fail --location --retry 5 --output "$archive" \
    "https://github.com/openssl/openssl/releases/download/openssl-$version/openssl-$version.tar.gz"
printf '%s  %s\n' 603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a "$archive" | sha256sum --check
tar -xzf "$archive" --strip-components=1 -C "$root/source"
export PATH="${ANDROID_NDK_ROOT:?}/toolchains/llvm/prebuilt/linux-x86_64/bin:$PATH"
export SOURCE_DATE_EPOCH=1790640000
cd "$root/source"
./Configure android-arm64 shared no-tests no-legacy no-module \
    -D__ANDROID_API__=26 -Wl,-z,max-page-size=16384 \
    -fdebug-compilation-dir=/src/openssl \
    --prefix=/usr/local --openssldir=/system/etc/security --libdir=lib
make -j"$(nproc)"
make DESTDIR="$root/staging" install_sw
mv "$root/staging/usr/local" "$root/install"
cp LICENSE.txt "$root/install/LICENSE.txt"
"$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strings" \
    "$root/install/lib/libcrypto.so" > "$root/crypto-strings.txt"
grep -Fx "OpenSSL $version 29 Sep 2026" "$root/crypto-strings.txt"
