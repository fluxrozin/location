#!/usr/bin/env bash
# Run from the repository root. Build only for physical iPhones.
set -euo pipefail
root="$PWD"
out="$root/modules/location-session/ios/IDevice.xcframework"
work=$(mktemp -d)
cd "$work"
archive=idevice.tar.gz
curl --fail --silent --show-error --location --retry 3 \
  https://codeload.github.com/jkcoxson/idevice/tar.gz/v0.1.68 -o "$archive"
echo "eb09df5481cc03bfd07e718c8e8fbebcf59bfb71d9ea12a78f7df9fdc37a2be6  $archive" | shasum -a 256 -c -
tar -xzf "$archive" --strip-components=1
git apply --no-index --unidiff-zero -p1 < "$root/third_party/verify-only.patch"
rustup target add aarch64-apple-ios
export BINDGEN_EXTRA_CLANG_ARGS="--sysroot=$(xcrun --sdk iphoneos --show-sdk-path)"
export IPHONEOS_DEPLOYMENT_TARGET=17.4
export CARGO_PROFILE_RELEASE_LTO=false CARGO_PROFILE_RELEASE_CODEGEN_UNITS=8
(cd ffi && cargo build --locked --release --target aarch64-apple-ios)
grep -q location_verified_tunnel ffi/idevice.h
grep -q location_dvt_probe ffi/idevice.h
cp ffi/idevice.h swift/include/
xcodebuild -create-xcframework -library target/aarch64-apple-ios/release/libidevice_ffi.a \
  -headers swift/include -output "$out"
