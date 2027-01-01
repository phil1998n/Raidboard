#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright 2027 Philipp Niebler. Additional terms in ADDITIONAL-TERMS.md.
# Offline. Place both original tarballs in .local/ssh-sources before running.
set -euo pipefail
cd "$(dirname "$0")/.."
if pgrep -x xcodebuild; then echo "Another build is active" >&2; exit 1; fi
root="$PWD"
src="$root/.local/ssh-sources"
(
    cd "$src"
    shasum -a 256 -c <<'HASHES'
d9ec76cbe34db98eec3539fe2c899d26b0c837cb3eb466a56b0f109cabf658f7  libssh2-1.11.1.tar.gz
809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03  openssl-3.5.10.tar.gz
HASHES
)
work=$(mktemp -d "$root/.local/ssh-build.XXXXXXXX")
echo "$work"
cd "$work"
tar -xzf "$src/libssh2-1.11.1.tar.gz"
ssh="$work/libssh2-1.11.1"
mkdir headers
cp "$ssh"/include/libssh2*.h headers/
cat > headers/module.modulemap <<'MODULE'
module RaidSSH [system] {
  header "libssh2.h"
  header "libssh2_sftp.h"
  export *
}
MODULE
args=()
for sdk in iphonesimulator iphoneos; do
    mkdir "$sdk"
    cd "$sdk"
    case "$sdk" in
        iphonesimulator) target=iossimulator-arm64-xcrun; triple=arm64-apple-ios18.0-simulator ;;
        iphoneos) target=ios64-xcrun; triple=arm64-apple-ios18.0 ;;
    esac
    tar -xzf "$src/openssl-3.5.10.tar.gz"
    crypto="$PWD/openssl-3.5.10"
    (
        cd "$crypto"
        CFLAGS="-target $triple -Os" ./Configure "$target" no-shared no-tests no-apps no-module no-dso no-engine no-autoload-config no-legacy no-ssl no-comp no-zlib no-docs &&
        make -j1 build_generated &&
        make -j1 libcrypto.a
    ) > crypto.log 2>&1 || { tail -12 crypto.log; exit 1; }
    echo "$sdk libcrypto ready"
    cmake -S "$ssh" -B ssh -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sdk" \
      -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0 -DCMAKE_BUILD_TYPE=MinSizeRel \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.10 -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF -DBUILD_EXAMPLES=OFF \
      -DENABLE_DEBUG_LOGGING=OFF -DCRYPTO_BACKEND=OpenSSL -DOPENSSL_INCLUDE_DIR="$crypto/include" \
      -DOPENSSL_CRYPTO_LIBRARY="$crypto/libcrypto.a" -DOPENSSL_USE_STATIC_LIBS=TRUE > ssh.log 2>&1 || { tail -22 ssh.log; exit 1; }
    cmake --build ssh --parallel 1 >> ssh.log 2>&1 || { tail -20 ssh.log; exit 1; }
    xcrun libtool -static -o libRaidSSH.a ssh/src/libssh2.a "$crypto/libcrypto.a" 2>archive.log || { tail -10 archive.log; exit 1; }
    args+=(-library "$PWD/libRaidSSH.a" -headers "$work/headers")
    cd "$work"
done
test ! -e "$root/Raidboard.xcodeproj/Vendor/RaidSSH.xcframework"
mkdir -p "$root/Raidboard.xcodeproj/Vendor"
xcodebuild -create-xcframework "${args[@]}" -output "$root/Raidboard.xcodeproj/Vendor/RaidSSH.xcframework"
cp "$ssh/COPYING" "$root/Raidboard/libssh2-LICENSE.txt"
cp "$crypto/LICENSE.txt" "$root/Raidboard/OpenSSL-LICENSE.txt"
