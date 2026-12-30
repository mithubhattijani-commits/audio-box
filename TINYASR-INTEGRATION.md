# Magic Box v1.0.30 — TinyASR integration (TAYYAR, deploy NAHI)

Date: 2026-12-30. Status: source ready in `~/workspace/magic-box-v1030-src`
(version `1.0.30+31`, copied from `magic-box-v1026-src` = v1.0.29+30,
build/cache excluded). **No deploy, no in-app update, no Drive upload,
no APK built** (signer blocker below). Phone test not requested from
the user; everything below was verified locally.

## Kya badla

Urdu on-device captions routing is now:
**TinyASR (arm64) → FastConformer (arm64/x86_64) → Whisper**.
Any failure/empty/non-Urdu-script output at a step falls through to
the next engine inside the same charge. Price unchanged: **100 coins**
per file/video, same charge-then-work + full refund on failure.
English stays on Whisper.

Why: 2026-12-30 A/B test (`~/workspace/tinyasr-test/REPORT.md`) —
TinyASR WER 7.0% vs FastConformer 11.7% (same 9 clips/256 words),
~40x realtime on VM, 31 MB model vs 135 MB. **Session mode only**:
file mode dropped a real voice note with long silence whole; session
mode transcribed it. Minimum word duration clamp 0.15 s (engine ends
small words at start+0.04 s, too short for karaoke), never overlapping
the next word. Urdu script guard: any Devanagari, or not-mostly-Arabic
script, throws → fallback (lone Latin code-switch like "ATV" passes).

## Files

New:
- `lib/services/tinyasr_service.dart` — supported check (Android
  arm64 only), download-once model+VAD, session transcription over
  MethodChannel (1 s PCM chunks), commit-event parsing, timing clamp,
  script guard, pure `engineOrder` for fallback logic.
- `android/app/src/main/kotlin/com/nigraantv/audiobox/TinyAsrNative.kt`
  — JNI declarations + `audio_box/tinyasr` channel handler on a single
  background thread (inference never blocks UI).
- `android/app/src/main/cpp/tinyasr_jni.c` + `tinyasr.h` — own JNI
  wrapper adapted from the TinyASR test app. pub.dev
  `tinyasr_flutter` is GPL and was NOT used.
- `android/app/src/main/jniLibs/arm64-v8a/libtinyasrjni.so` — 1.9 MB,
  ARM aarch64, stripped, 4 JNI symbols verified (`llvm-nm -D`).
  Built from `~/workspace/tinyasr-test` arm64 Rust lib
  (`libtinyasr.a`) with NDK 28.2 clang, same recipe as test app.
  Rebuild: `tools/build-tinyasr-jni.sh` (committed prebuilt so CI
  needs no Rust/NDK step; `.so` is not gitignored). The repo push
  route cannot carry binary files, so the .so is committed as base64
  text at `android/app/tinyasr/libtinyasrjni.so.b64` (decoded sha256
  `0280a9e7…ad9cc4c`, re-measured) and `build.gradle.kts` decodes it
  into jniLibs before the JNI merge tasks.
- `test/tinyasr_v1030_test.dart` — 14 tests (below).
- `tools/build-tinyasr-jni.sh`, this file.

Changed:
- `pubspec.yaml` — version `1.0.30+31` only.
- `lib/services/on_device_transcription_service.dart` — Urdu routing
  loop above (one shared WAV extract); coins/refund untouched.
- `lib/services/app_startup.dart` — TinyASR auto-download once in
  background on arm64 (same pattern as Kokoro/FastConformer).
- `lib/screens/coins_screen.dart` — AI Engines row
  "Urdu Captions — TinyASR" (Ready/Download ~32 MB, "Not on this
  phone" on non-arm64), FastConformer row relabelled backup engine,
  TinyASR attribution line added.
- `android/.../MainActivity.kt` — registers `audio_box/tinyasr`.

## Model hosting / download-once

Verified: repo `github.com/dkaraush/tinyasr`, models in `models/`,
current commit = tested commit. Pinned to commit, never a branch:

- `https://raw.githubusercontent.com/dkaraush/tinyasr/c2e03f26442ab2e4b9e14c3919a85eede2f86d84/models/hi-mr-ur.tzf.gz`
  — 31,845,599 B, sha256 `5f537351…cff3840` (matches test report,
  re-measured locally). Decompressed `hi-mr-ur.tzf` 42,916,681 B,
  sha256 `8b936c34…4a133`.
- `…/models/silero_vad.onnx.gz` — 1,936,861 B, sha256
  `4f4fd094…bc13`. Decompressed 2,204,103 B, sha256 `f6f4407b…9b31`.

Total download 33,782,460 B (~32 MiB). Flow: gz → `.part`, size +
SHA-256 verified, streamed gzip decompress → `.part`, raw size +
SHA-256 pinned as ready state, rename into `<app support>/tinyasr/`.
Verified files are never re-downloaded (app updates included);
concurrent callers share one transfer. Model is NOT bundled in the
APK (only the 1.9 MB native lib is added; arm64 split APK grows by
~that much). License Apache-2.0; YODAS CC BY + Silero MIT attribution
shown in Coins > AI Engines.

Note: FastConformer 135 MB auto-download still runs too (it is the
fallback). Dropping it later is a separate decision once TinyASR is
phone-proven.

## Verification (local, khud kiya)

- `flutter analyze` — **No issues found**.
- New tests: `test/tinyasr_v1030_test.dart` 14/14 (model pin,
  fallback order arm64/x86_64/armeabi/English, 100 coins, commit/
  replace/partial parsing, malformed events, timing clamp incl.
  no-overlap, script guard Urdu/Devanagari/Roman/empty).
- Relevant: tinyasr + fastconformer + caption_script + coins = 50/50.
- Full suite: **264 passed, 1 skipped, all passed**.
- Native `.so`: ELF ARM aarch64, JNI symbols present.
- Model/VAD hashes re-measured locally, match the test report.

## APK — BLOCKER (nahi bana)

Release APK was **not** built and no debug-signed APK was made.
Magic Box signer (`com.nigraantv.audiobox`, alias `audiobox`,
SHA-256 `f0f9b8a7…34e2d`) lives only as
`android/app/audiobox-release.keystore.enc` decrypted in CI with the
`KEYSTORE_PASSPHRASE` GitHub secret; the passphrase is not in this
workspace (`~/workspace/keystores/` has no Magic Box key, and the
keystore-pack passwords file has no Magic Box entry). So a correctly
signed local APK is impossible here — CI build (existing workflow)
is the path when the user orders it.
Also: Kotlin compile could not be verified on this VM (Gradle daemon
fails to dispatch here; wrapper jar is absent from the source copy,
as in the original). Dart analyze + tests are clean; Kotlin/JNI
packaging will first be proven by the CI build.

## Baqi risk

- **Phone speed/quality unverified** — VM was ~40x realtime, vendor
  claims 48x on a flagship; aam phone par session-mode speed, RAM
  (~116 MB maxRSS on VM) and real-video captions still need a phone
  pass before calling it done/replacing anything.
- Hindi-lehja clips were still 19–24% WER in the A/B test (better
  than FastConformer, not solved).
- First Urdu use on a phone without the model triggers the ~32 MB
  download inside the charged transcription (same pattern as
  FastConformer today; startup auto-download usually beats it).
- Raw GitHub hosting: pinned commit + SHA guard against changes, but
  availability/rate limits of raw.githubusercontent.com are upstream's.
- Concurrent caption jobs: TinyASR serializes (second call throws →
  falls back to FastConformer), native session is single by design.
