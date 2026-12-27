#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Put the prebuilt parts of an official Husk release where the app build expects
# them, so that only the app itself has to be compiled: QEMU, ANGLE, MoltenVK,
# the PS4 library, the Java runtime, Android system files, guest kernel and ROMs.
#
# The binaries are upstream's, built from upstream's sources. Changes to any of
# them (including src/java-framework and src/ios-jit) do NOT take effect through
# this route. Changes to src/app, src/translation-layer and
# src/translation-layer-next do.
#
# Usage: scripts/fetch_prebuilt_from_release.sh [path-to-Husk.ipa]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAG=3.5
SHA256=a3ba370ffd921393c5d60bb2ad0344d654534325b1e1346e4e25bd979d0c266b
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

IPA="${1:-}"
if [ -z "$IPA" ]; then
    IPA="$TMP/Husk.ipa"
    curl -fL --retry 3 -o "$IPA" "https://github.com/Leviidev/Husk/releases/download/$TAG/Husk.ipa"
fi

if command -v sha256sum >/dev/null 2>&1; then
    GOT="$(sha256sum "$IPA" | cut -d' ' -f1)"
else
    GOT="$(shasum -a 256 "$IPA" | cut -d' ' -f1)"
fi
[ "$GOT" = "$SHA256" ] || { echo "checksum mismatch for $IPA: $GOT" >&2; exit 1; }

unzip -q "$IPA" 'Payload/Husk.app/*' -d "$TMP"
APP="$TMP/Payload/Husk.app"

LIB="$ROOT/build/ios-arm64/lib"
SYSLIB="$ROOT/build/ios-arm64/sysroot/lib"
BIOS="$ROOT/third_party/build/qemu-10.0.12-utm/pc-bios"
mkdir -p "$LIB" "$SYSLIB" "$BIOS" "$ROOT/guests/phase0"

cp "$APP/Frameworks/libqemu-aarch64-softmmu.dylib" "$APP/Frameworks/libhuskps4.dylib" "$LIB/"
cp "$APP/Frameworks/libANGLE-shared.dylib" "$SYSLIB/"
rm -rf "$ROOT/build/java-runtime" "$ROOT/build/android-system"
cp -R "$APP/java-runtime" "$ROOT/build/java-runtime"
cp -R "$APP/android-system" "$ROOT/build/android-system"
cp "$APP/vmlinuz-virt" "$APP/initramfs-virt" "$ROOT/guests/phase0/"
cp "$APP"/pc-bios/*.rom "$BIOS/"
bzip2 -c "$APP/edk2-aarch64-code.fd" > "$BIOS/edk2-aarch64-code.fd.bz2"

# project.yml wants an xcframework; the release carries the plain framework.
rm -rf "$LIB/MoltenVK.xcframework"
if command -v xcodebuild >/dev/null 2>&1; then
    xcodebuild -create-xcframework -framework "$APP/Frameworks/MoltenVK.framework" \
        -output "$LIB/MoltenVK.xcframework"
else
    echo "warning: no xcodebuild, MoltenVK.xcframework not made" >&2
fi

echo "==> prebuilt parts from Husk $TAG are in place"
