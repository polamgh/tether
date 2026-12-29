#!/bin/bash
# Builds tinyasr (on-device speech recognition for dictation) from its pinned source and unpacks the Persian + English
# model into ios/Vendor/TinyASR, which git ignores. Run once before xcodegen. Needs Rust (rustup) and Xcode.
# tinyasr is GPL-3.0-or-later with a permission for app stores: see NOTICE.
set -euo pipefail
COMMIT=8bdecc4d2bdd3eb53f3c7961372f8b102ea86dd0
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/ios/Vendor/TinyASR"
[ "$(cat "$OUT/COMMIT" 2>/dev/null || true)" = "$COMMIT" ] && { echo "tinyasr $COMMIT is in place"; exit 0; }
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
git -C "$WORK" init -q src && cd "$WORK/src"
git remote add origin "${TINYASR_REPO:-https://github.com/dkaraush/tinyasr}"
git sparse-checkout set --no-cone /src/ /include/ /Cargo.toml '/LICENSE*' /README.md /models/en-fa.tzf.gz /models/silero_vad.onnx.gz /models/tinylid.bin.gz
git fetch -q --depth 1 --filter=blob:none origin "$COMMIT" && git checkout -q FETCH_HEAD
shasum -a 256 -c <<'SUMS'
026ec5da9f9eede7619f2c18e1fe2766a389dd6368f998572d2edc7cb9e36411  models/en-fa.tzf.gz
4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13  models/silero_vad.onnx.gz
3c5a84e8ef21c8245f07a9fe1f3ea2c0bf1366b2a2db7ecc26668d491ecf8e79  models/tinylid.bin.gz
SUMS
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
export IPHONEOS_DEPLOYMENT_TARGET=16.0
for t in aarch64-apple-ios aarch64-apple-ios-sim; do
  cargo build --release --features c-api --target "$t"
  xcrun strip -S -x "target/$t/release/libtinyasr.a" 2>/dev/null || true
done
mkdir headers && cp include/tinyasr.h include/tinylid.h headers/
printf 'module CTinyASR {\n  header "tinyasr.h"\n  header "tinylid.h"\n  export *\n}\n' > headers/module.modulemap
mkdir -p "$OUT/Models" && rm -rf "$OUT/TinyASR.xcframework"
xcodebuild -create-xcframework -library target/aarch64-apple-ios/release/libtinyasr.a -headers headers \
  -library target/aarch64-apple-ios-sim/release/libtinyasr.a -headers headers -output "$OUT/TinyASR.xcframework" >/dev/null
for m in en-fa.tzf silero_vad.onnx tinylid.bin; do gunzip -c "models/$m.gz" > "$OUT/Models/$m"; done
cp LICENSE LICENSE-EXCEPTION.md "$OUT/"
echo "$COMMIT" > "$OUT/COMMIT"
echo "tinyasr is ready in ios/Vendor/TinyASR"
