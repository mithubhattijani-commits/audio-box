#!/bin/bash
# Rebuild libtinyasrjni.so (arm64-v8a) for Magic Box v1.0.30+.
#
# The .so in android/app/src/main/jniLibs/arm64-v8a/ is committed
# prebuilt so CI needs no Rust/NDK step. Rebuild only when the
# upstream tinyasr commit changes:
#   1. Clone https://github.com/dkaraush/tinyasr at the pinned
#      commit (TinyAsrService.upstreamCommit).
#   2. cargo build --release --features c-api \
#        --target aarch64-linux-android
#   3. TINYASR_A=/path/to/libtinyasr.a bash tools/build-tinyasr-jni.sh
# Engine license Apache-2.0; model YODAS CC BY (attribution in
# Coins > AI Engines); Silero VAD MIT. Never use the GPL
# pub.dev tinyasr_flutter package.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${TINYASR_A:?set TINYASR_A to the arm64 libtinyasr.a path}"
NDK="${ANDROID_NDK_HOME:-$HOME/Android/sdk/ndk/28.2.13676358}"
BIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"
OUT=android/app/src/main/jniLibs/arm64-v8a/libtinyasrjni.so
mkdir -p "$(dirname "$OUT")"
"$BIN/aarch64-linux-android24-clang" -O2 -shared -fPIC \
  -I android/app/src/main/cpp \
  android/app/src/main/cpp/tinyasr_jni.c "$TINYASR_A" \
  -o "$OUT" -llog -landroid -lm -ldl
"$BIN/llvm-strip" "$OUT"
ls -lh "$OUT"
"$BIN/llvm-nm" -D "$OUT" | grep Java_com_nigraantv_audiobox_TinyAsrNative
