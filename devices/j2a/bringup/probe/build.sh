#!/bin/zsh
# Build nandprobe for iOS 9 armv7 (see apps/legacy-ios9-armv7/ARMv7Probe/scripts/build.sh for the SDK notes).
set -euo pipefail
cd "$(dirname "$0")"
SDK="${IOS_SDK:-$HOME/.legacy-ios-sdks/iPhoneOS9.3.sdk}"
mkdir -p build
xcrun clang -arch armv7 -isysroot "$SDK" -miphoneos-version-min=9.0 -O2 -Wall -Wl,-ld_classic \
  -framework IOKit -framework CoreFoundation nandprobe.c -o build/nandprobe
ldid -S build/nandprobe
lipo -info build/nandprobe
