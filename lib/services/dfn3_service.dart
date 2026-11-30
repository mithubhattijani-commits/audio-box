/// DeepFilterNet 3 (DFN3) on-device voice enhancement.
///
/// A faithful Dart port of the OFFICIAL libDF DSP pipeline
/// (DeepFilterNet Rust `libDF` + `tract` frame loop) around the
/// DeepFilterNet3 ONNX graphs, VERIFIED against the official
/// `deep-filter` v0.5.6 binary — see
/// ~/workspace/dfn3-poc/dfn3_ref.py (Python reference) and
/// ~/workspace/dfn3-poc/dfn3_stream_ref.py (streaming reference).
///
/// Verification (user's 11 s voice note, official binary output as
/// reference):
///   * full-file batch:   output-vs-reference SNR 30.16 dB, corr 0.9995
///   * streaming, 600-frame chunks, GRU state carried:
///     SNR 30.11 dB, corr 0.9995 — i.e. identical to batch.
///   * plain chunking WITHOUT state: 13.1 dB (GRU re-warm at every
///     boundary). Warm-up context does not fix it (17.4 dB best).
/// So the app runs the STREAMING graphs (see below), 600-frame
/// chunks, GRU hidden states carried across chunks — constant
/// memory for any file length, no boundary artefacts.
///
/// The streaming graphs are the stock DeepFilterNet3 graphs with ONE
/// surgery each (see ~/workspace/dfn3-poc/make_stream_graphs.py):
/// every GRU's initial_h (a zeros ConstantOfShape) is exposed as a
/// graph input, and its Y_h (final hidden state) as a graph output.
/// No weights changed; the batch graphs on the website are untouched.
/// The [3,3] convs only look FORWARD in time (kernel 3, pads
/// [0,1,0,1] + the graph's own 2-frame end Pad), so no conv state
/// is needed — each chunk is fed with a 2-frame right overlap (the
/// next chunk's first 2 frames) and only its own frames' outputs
/// are used.
///
/// Pipeline (per spectrum frame, 48 kHz, FFT 960, hop 480):
///   analysis (Vorbis window, wnorm 1/960) -> feat_erb (band power
///   -> dB -> EMA mean norm, alpha 0.99, /40) + feat_cplx (first 96
///   bins, EMA unit norm, alpha 0.99) -> enc (streaming) -> erb_dec
///   (ERB gains) + df_dec (deep-filter coefs) -> apply_stages
///   (lsnr thresholds -15 / 35 / 35) -> gains applied to the
///   spectrum frame 2 frames back (lookahead 2), DF replaces bins
///   0..95 with the sum over 5 buffered spectra -> synthesis
///   (unnormalized inverse FFT, Vorbis window, overlap-add).
///
/// [enhance] takes a 48 kHz mono WAV and writes a 48 kHz mono WAV.
/// The caller (AudioEnhanceService) decodes any input to that
/// format with ffmpeg first, and applies the polish chain
/// (EQ -> compressor -> loudnorm) after DFN3 — DFN3 replaces ONLY
/// the old `afftdn` denoise step. A missing pack, a failed session,
/// or any error returns false (fail-soft); the caller then falls
/// back to the old ffmpeg chain. Nothing here ever throws.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:onnxruntime/onnxruntime.dart';

import 'dfn3_fft.dart';

/// Pack id in [ModelPackService] (streaming graphs + config.ini).
const String kDfn3PackId = 'dfn3';

/// Streaming model file names inside the pack.
const String kDfn3EncFile = 'enc_stream.onnx';
const String kDfn3ErbDecFile = 'erb_dec_stream.onnx';
const String kDfn3DfDecFile = 'df_dec_stream.onnx';

/// Model chunk size in spectrum frames (6 s). Verified: 600-frame
/// chunks match the full-file batch at 30.11 dB vs 30.16 dB.
const int kDfn3ChunkFrames = 600;

/// Right-overlap frames per chunk (the convs' 2-frame lookahead).
const int kDfn3ChunkOverlap = 2;

class Dfn3Service {
  Dfn3Service._();

  static final Dfn3Service instance = Dfn3Service._();

  static bool _envReady = false;

  static void _ensureEnv() {
    if (_envReady) return;
    OrtEnv.instance.init();
    _envReady = true;
  }

  /// Enhances the 48 kHz mono WAV at [inWav] and writes a 48 kHz
  /// mono WAV to [outWav]. The three streaming model files must be
  /// the pack's files (resolved by the caller via ModelPackService).
  /// Returns false on any failure (caller falls back).
  /// The work is synchronous (Dart DSP + blocking ONNX FFI calls),
  /// so the production caller runs it in a background isolate via
  /// [dfn3IsolateJob] + `compute`; this wrapper is for tests and
  /// short files.
  Future<bool> enhance(
    String inWav,
    String outWav, {
    required File encModel,
    required File erbDecModel,
    required File dfDecModel,
  }) async {
    return enhanceSync(
      inWav,
      outWav,
      encModelPath: encModel.path,
      erbDecModelPath: erbDecModel.path,
      dfDecModelPath: dfDecModel.path,
    );
  }

  /// The ERB filterbank band sizes (bins per band, sums to 481) —
  /// the same computation the engine uses. Exposed so tests can
  /// pin it against the libDF reference values.
  @visibleForTesting
  static List<int> erbBandSizesForTest() =>
      _Dfn3Engine._erbFb(48000, 960, 32, 2);

  /// Synchronous core of [enhance] (pure Dart + FFI, no platform
  /// channels — safe to call from a background isolate).
  static bool enhanceSync(
    String inWav,
    String outWav, {
    required String encModelPath,
    required String erbDecModelPath,
    required String dfDecModelPath,
  }) {
    try {
      final Float32List? pcm = _readWav48kMono(inWav);
      if (pcm == null || pcm.isEmpty) return false;
      final File encModel = File(encModelPath);
      final File erbDecModel = File(erbDecModelPath);
      final File dfDecModel = File(dfDecModelPath);
      if (!encModel.existsSync() ||
          !erbDecModel.existsSync() ||
          !dfDecModel.existsSync()) {
        return false;
      }
      _ensureEnv();
      OrtSession? encSession;
      OrtSession? erbSession;
      OrtSession? dfSession;
      try {
        encSession = OrtSession.fromFile(encModel, OrtSessionOptions());
        erbSession =
            OrtSession.fromFile(erbDecModel, OrtSessionOptions());
        dfSession = OrtSession.fromFile(dfDecModel, OrtSessionOptions());
        final _Dfn3Engine engine = _Dfn3Engine(
          encSession: encSession,
          erbSession: erbSession,
          dfSession: dfSession,
        );
        final Float32List? enhanced = engine.enhance(pcm);
        if (enhanced == null) return false;
        return _writeWav48kMono(outWav, enhanced);
      } finally {
        encSession?.release();
        erbSession?.release();
        dfSession?.release();
      }
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------------------------
  // WAV I/O (16-bit PCM, 48 kHz, mono). Minimal, strict: anything
  // unexpected returns null/false instead of guessing.
  // ------------------------------------------------------------------

  static Float32List? _readWav48kMono(String path) {
    try {
      final Uint8List bytes = File(path).readAsBytesSync();
      if (bytes.length < 44) return null;
      if (String.fromCharCodes(bytes.sublist(0, 4)) != 'RIFF' ||
          String.fromCharCodes(bytes.sublist(8, 12)) != 'WAVE') {
        return null;
      }
      // Walk chunks to find fmt + data (ffmpeg writes fmt first,
      // but be robust to extra chunks like LIST/fact).
      int off = 12;
      int? sampleRate, channels, bitsPerSample;
      int? dataOff, dataLen;
      while (off + 8 <= bytes.length) {
        final String id = String.fromCharCodes(bytes.sublist(off, off + 4));
        final int size = bytes.buffer
            .asByteData()
            .getUint32(off + 4, Endian.little);
        if (id == 'fmt ') {
          if (size < 16 || off + 8 + size > bytes.length) return null;
          final ByteData fmt =
              bytes.buffer.asByteData(off + 8, size);
          final int audioFormat = fmt.getUint16(0, Endian.little);
          if (audioFormat != 1) return null; // PCM only
          channels = fmt.getUint16(2, Endian.little);
          sampleRate = fmt.getUint32(4, Endian.little);
          bitsPerSample = fmt.getUint16(14, Endian.little);
        } else if (id == 'data') {
          dataOff = off + 8;
          dataLen = size;
          break;
        }
        off += 8 + size + (size % 2);
      }
      if (sampleRate != 48000 || channels != 1 || bitsPerSample != 16) {
        return null;
      }
      if (dataOff == null || dataLen == null) return null;
      final int n = dataLen ~/ 2;
      if (dataOff + dataLen > bytes.length) return null;
      final Float32List pcm = Float32List(n);
      final ByteData data = bytes.buffer.asByteData(dataOff, dataLen);
      for (int i = 0; i < n; i++) {
        pcm[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
      }
      return pcm;
    } catch (_) {
      return null;
    }
  }

  static bool _writeWav48kMono(String path, Float32List pcm) {
    try {
      final int n = pcm.length;
      final int dataLen = n * 2;
      final Uint8List bytes = Uint8List(44 + dataLen);
      final ByteData b = bytes.buffer.asByteData();
      void tag(int off, String s) {
        for (int i = 0; i < 4; i++) {
          bytes[off + i] = s.codeUnitAt(i);
        }
      }

      tag(0, 'RIFF');
      b.setUint32(4, 36 + dataLen, Endian.little);
      tag(8, 'WAVE');
      tag(12, 'fmt ');
      b.setUint32(16, 16, Endian.little);
      b.setUint16(20, 1, Endian.little); // PCM
      b.setUint16(22, 1, Endian.little); // mono
      b.setUint32(24, 48000, Endian.little);
      b.setUint32(28, 48000 * 2, Endian.little); // byte rate
      b.setUint16(32, 2, Endian.little); // block align
      b.setUint16(34, 16, Endian.little); // bits
      tag(36, 'data');
      b.setUint32(40, dataLen, Endian.little);
      for (int i = 0; i < n; i++) {
        final double v = pcm[i].clamp(-1.0, 1.0);
        b.setInt16(44 + i * 2, (v * 32767.0).round(), Endian.little);
      }
      File(path).writeAsBytesSync(bytes);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------------------------
  // Core enhancement (synchronous; the caller runs it off the UI
  // thread if the file is long — see AudioEnhanceService).
  // ------------------------------------------------------------------
}

/// Background-isolate entry point for [compute] (same pattern as
/// onnx_isolate.dart: the ONNX FFI calls are synchronous and would
/// block the UI thread — Android raises ANR after ~5 s — so the
/// whole DFN3 run happens in a background isolate). Args (List,
/// compute convention):
///   [encModelPath, erbDecModelPath, dfDecModelPath, inWav48k, outWav48k]
/// Returns true when the enhanced WAV was written. Pure Dart + FFI
/// only — no platform channels in here. The model paths are resolved
/// on the calling isolate (path_provider cannot run here).
bool dfn3IsolateJob(List<dynamic> args) {
  try {
    return Dfn3Service.enhanceSync(
      args[3] as String,
      args[4] as String,
      encModelPath: args[0] as String,
      erbDecModelPath: args[1] as String,
      dfDecModelPath: args[2] as String,
    );
  } catch (_) {
    return false;
  }
}

// ====================================================================
// libDF DSP state + frame loop (port of dfn3_ref.py DFState).
// ====================================================================

class _Dfn3Engine {
  _Dfn3Engine({
    required this.encSession,
    required this.erbSession,
    required this.dfSession,
  });

  final OrtSession encSession;
  final OrtSession erbSession;
  final OrtSession dfSession;

  static const int sr = 48000;
  static const int fftSize = 960;
  static const int hop = 480;
  static const int nFreqs = 481;
  static const int nbErb = 32;
  static const int nbDf = 96;
  static const int dfOrder = 5;
  static const int lookahead = 2;
  static const double normAlpha = 0.99;
  static const double minDbThresh = -15.0;
  static const double maxDbErbThresh = 35.0;
  static const double maxDbDfThresh = 35.0;

  // GRU state input/output names per streaming graph (see
  // make_stream_graphs.py). Y_h outputs keep the tensor names.
  static const List<(String, String)> _encGru = <(String, String)>[
    ('emb_gru_GRU_h0', '/emb_gru/GRU_output_1'),
  ];
  static const List<(String, String)> _erbGru = <(String, String)>[
    ('emb_gru_GRU_h0', '/emb_gru/GRU_output_1'),
    ('emb_gru_GRU_1_h0', '/emb_gru/GRU_1_output_1'),
  ];
  static const List<(String, String)> _dfGru = <(String, String)>[
    ('df_gru_gru_GRU_h0', '/df_gru/gru/GRU_output_1'),
    ('df_gru_gru_GRU_1_h0', '/df_gru/gru/GRU_1_output_1'),
  ];

  // GRU hidden states, carried across chunks, keyed by
  // "<graph>:<h0 input name>". The key MUST include the graph:
  // enc and erb_dec both have a GRU named /emb_gru/GRU (so the
  // same h0 input name 'emb_gru_GRU_h0'), but they are different
  // GRUs with different states — a flat map keyed by h0 alone
  // mixes them up and the chunked output diverges (measured:
  // 14 dB instead of 30 dB). The Python reference keys by graph
  // first for the same reason.
  final Map<String, Float32List?> _gruState = <String, Float32List?>{};

  late final Float32List _window = _vorbisWindow(fftSize);
  late final List<int> _erb = _erbFb(sr, fftSize, nbErb, 2);
  // wnorm = 1 / (window_size^2 / (2*frame_size)) = 1/960.
  static const double _wnorm = 1.0 / (960.0 * 960.0 / (2 * 480.0));

  final Float32List _analysisMem = Float32List(fftSize - hop);
  final Float32List _synthesisMem = Float32List(fftSize - hop);
  // init_mean_norm_state: linspace(-60, -90, 32).
  final Float32List _meanNormState =
      _linspace(-60.0, -90.0, nbErb);
  // init_unit_norm_state: linspace(0.001, 0.0001, 96).
  final Float32List _unitNormState =
      _linspace(0.001, 0.0001, nbDf);

  static Float32List _linspace(double a, double b, int n) {
    final Float32List out = Float32List(n);
    for (int i = 0; i < n; i++) {
      out[i] = a + (b - a) * i / (n - 1);
    }
    return out;
  }

  static double _freq2erb(double f) =>
      9.265 * math.log(1.0 + f / (24.7 * 9.265));

  static double _erb2freq(double e) =>
      24.7 * 9.265 * (math.exp(e / 9.265) - 1.0);

  /// libDF::erb_fb — number of FFT bins per ERB band (sums to 481).
  /// Ported from dfn3_ref.py (which ports libDF transforms.rs);
  /// the result is validated by test/dfn3_service_test.dart.
  static List<int> _erbFb(
      int sr, int fftSize, int nbBands, int minNbFreqs) {
    final int nyq = sr ~/ 2;
    final double freqWidth = sr / fftSize;
    final double erbLow = _freq2erb(0.0);
    final double erbHigh = _freq2erb(nyq.toDouble());
    final double step = (erbHigh - erbLow) / nbBands;
    final List<int> erb = List<int>.filled(nbBands, 0);
    int prevFreq = 0;
    int freqOver = 0;
    for (int i = 1; i <= nbBands; i++) {
      final double f = _erb2freq(erbLow + i * step);
      final int fb = (f / freqWidth).round();
      int nbFreqs = fb - prevFreq - freqOver;
      if (nbFreqs < minNbFreqs) {
        freqOver = minNbFreqs - nbFreqs;
        nbFreqs = minNbFreqs;
      } else {
        freqOver = 0;
      }
      erb[i - 1] = nbFreqs;
      prevFreq = fb;
    }
    erb[nbBands - 1] += 1;
    final int tooLarge = erb.fold(0, (a, b) => a + b) - (fftSize ~/ 2 + 1);
    if (tooLarge > 0) erb[nbBands - 1] -= tooLarge;
    return erb;
  }

  static Float32List _vorbisWindow(int n) {
    final Float32List w = Float32List(n);
    for (int i = 0; i < n; i++) {
      final double s =
          math.sin(0.5 * math.pi * (i + 0.5) / (n / 2));
      w[i] = math.sin(0.5 * math.pi * s * s);
    }
    return w;
  }

  /// frame_analysis: 480 new samples -> 481-bin complex spectrum.
  /// Returns (re, im) of length 481.
  (Float32List, Float32List) _analysis(Float32List frame) {
    final Float32List buf = Float32List(fftSize);
    for (int i = 0; i < fftSize - hop; i++) {
      buf[i] = _analysisMem[i] * _window[i];
    }
    for (int i = 0; i < hop; i++) {
      buf[fftSize - hop + i] = frame[i] * _window[fftSize - hop + i];
    }
    _analysisMem.setRange(0, hop, frame);
    final (Float32List, Float32List) spec = Dfn3Fft.rfft960(buf);
    final Float32List re = spec.$1, im = spec.$2;
    for (int k = 0; k < nFreqs; k++) {
      re[k] = (re[k] * _wnorm);
      im[k] = (im[k] * _wnorm);
    }
    return (re, im);
  }

  /// frame_synthesis: 481-bin complex spectrum -> 480 samples.
  Float32List _synthesis(Float32List re, Float32List im) {
    final Float32List x = Dfn3Fft.irfft960(re, im);
    for (int i = 0; i < fftSize; i++) {
      x[i] = x[i] * _window[i];
    }
    final Float32List out = Float32List(hop);
    for (int i = 0; i < hop; i++) {
      out[i] = x[i] + _synthesisMem[i];
    }
    _synthesisMem.setRange(0, fftSize - hop, x.sublist(hop));
    return out;
  }

  /// ERB features: band power -> dB -> EMA mean norm -> /40.
  Float32List _featErb(Float32List re, Float32List im) {
    final Float32List out = Float32List(nbErb);
    int idx = 0;
    for (int b = 0; b < nbErb; b++) {
      final int bandSize = _erb[b];
      double sum = 0.0;
      for (int k = 0; k < bandSize; k++) {
        final double r = re[idx + k], ii = im[idx + k];
        sum += r * r + ii * ii;
      }
      out[b] = sum / bandSize;
      idx += bandSize;
    }
    for (int b = 0; b < nbErb; b++) {
      out[b] = (math.log(out[b] + 1e-10) / math.ln10 * 10);
    }
    for (int b = 0; b < nbErb; b++) {
      _meanNormState[b] =
          out[b] * (1.0 - normAlpha) + _meanNormState[b] * normAlpha;
    }
    for (int b = 0; b < nbErb; b++) {
      out[b] = (out[b] - _meanNormState[b]) / 40.0;
    }
    return out;
  }

  /// Complex features (first 96 bins): unit-norm by EMA magnitude.
  /// Returns interleaved (re, im) as two Float32Lists of length 96.
  (Float32List, Float32List) _featCplx(
      Float32List re, Float32List im) {
    final Float32List xr = Float32List(nbDf);
    final Float32List xi = Float32List(nbDf);
    for (int k = 0; k < nbDf; k++) {
      final double mag = math.sqrt(re[k] * re[k] + im[k] * im[k]);
      _unitNormState[k] =
          mag * (1.0 - normAlpha) + _unitNormState[k] * normAlpha;
      final double s = math.sqrt(_unitNormState[k]);
      xr[k] = re[k] / s;
      xi[k] = im[k] / s;
    }
    return (xr, xi);
  }

  /// apply_interp_band_gain: multiply each FFT bin by its ERB gain.
  void _applyMask(Float32List re, Float32List im, Float32List gains) {
    int idx = 0;
    for (int b = 0; b < nbErb; b++) {
      final double g = gains[b];
      final int bandSize = _erb[b];
      for (int k = 0; k < bandSize; k++) {
        re[idx + k] *= g;
        im[idx + k] *= g;
      }
      idx += bandSize;
    }
  }

  /// DfTract::apply_stages with the binary defaults (-15 / 35 / 35).
  /// Returns (applyGains, applyGainZeros, applyDf).
  static (bool, bool, bool) _applyStages(double lsnr) {
    if (lsnr < minDbThresh) return (false, true, false);
    if (lsnr > maxDbErbThresh) return (false, false, false);
    if (lsnr > maxDbDfThresh) return (true, false, false);
    return (true, false, true);
  }

  /// Runs one ONNX session with the GRU states for [gru] attached,
  /// returning outputs by name and carrying the new Y_h states.
  /// [graph] identifies the model ('enc' / 'erb_dec' / 'df_dec')
  /// and is part of the state key (see [_gruState]).
  /// Every OrtValue in [feeds] (caller's tensors + the GRU state
  /// tensors created here) is released before returning.
  Map<String, Float32List> _runWithState(
    OrtSession session,
    String graph,
    List<(String, String)> gru,
    Map<String, OrtValue> feeds,
    List<String> outNames,
  ) {
    final OrtRunOptions runOptions = OrtRunOptions();
    List<OrtValue?>? outputs;
    try {
      for (final (String h0, String _) in gru) {
        feeds[h0] = OrtValueTensor.createTensorWithDataList(
          _gruState['$graph:$h0'] ?? Float32List(256),
          <int>[1, 1, 256],
        );
      }
      outputs = session.run(runOptions, feeds);
      final Map<String, Float32List> res = <String, Float32List>{};
      final List<String> names = session.outputNames;
      for (int i = 0; i < names.length && i < outputs.length; i++) {
        final OrtValue? v = outputs[i];
        if (v is OrtValueTensor && outNames.contains(names[i])) {
          res[names[i]] = _flattenToFloat32(v.value);
        }
      }
      // Carry the new hidden states forward.
      for (final (String h0, String yh) in gru) {
        final int idx = names.indexOf(yh);
        if (idx >= 0 && idx < outputs.length) {
          final OrtValue? v = outputs[idx];
          if (v is OrtValueTensor) {
            _gruState['$graph:$h0'] = _flattenToFloat32(v.value);
          }
        }
      }
      return res;
    } finally {
      if (outputs != null) {
        for (final OrtValue? o in outputs) {
          o?.release();
        }
      }
      for (final OrtValue v in feeds.values) {
        v.release();
      }
      runOptions.release();
    }
  }

  /// Flattens an OrtValueTensor payload (typed list or nested lists)
  /// into a fresh Float32List. Same shape as the helper in
  /// OnnxImageService (kept local so this service stays standalone).
  static Float32List _flattenToFloat32(Object? value) {
    if (value is Float32List) return Float32List.fromList(value);
    if (value is List) {
      final List<double> flat = <double>[];
      void walk(Object? v) {
        if (v is List) {
          for (final Object? e in v) {
            walk(e);
          }
        } else if (v is num) {
          flat.add(v.toDouble());
        }
      }

      walk(value);
      return Float32List.fromList(flat);
    }
    return Float32List(0);
  }

  /// Full pipeline: [pcm] is 48 kHz mono float samples; returns the
  /// enhanced samples (same length), or null if any model run
  /// failed (the caller then falls back to the old chain).
  Float32List? enhance(Float32List pcm) {
    final int nFrames = (pcm.length + hop - 1) ~/ hop;
    // ---- Pass 1: analysis + features, in order, with skip logic.
    final List<Float32List> spectraRe = <Float32List>[];
    final List<Float32List> spectraIm = <Float32List>[];
    final List<Float32List> featsErb = <Float32List>[];
    final List<Float32List> featsCplxRe = <Float32List>[];
    final List<Float32List> featsCplxIm = <Float32List>[];
    // frameKind: -1 = zero (skipped), else spectrum-frame index.
    final List<int> frameKind = <int>[];
    int skipCounter = 0;
    for (int t = 0; t < nFrames; t++) {
      final Float32List frame = Float32List(hop);
      final int start = t * hop;
      final int len = math.min(hop, pcm.length - start);
      if (len > 0) frame.setRange(0, len, pcm.sublist(start, start + len));
      // tract process(): RMS = mean of squares (NOT sqrt).
      double ms = 0.0;
      for (int i = 0; i < hop; i++) {
        ms += frame[i] * frame[i];
      }
      ms /= hop;
      if (ms < 1e-7) {
        skipCounter++;
      } else {
        skipCounter = 0;
      }
      if (skipCounter > 5) {
        frameKind.add(-1);
        continue;
      }
      final (Float32List, Float32List) spec = _analysis(frame);
      featsErb.add(_featErb(spec.$1, spec.$2));
      final (Float32List, Float32List) cx =
          _featCplx(spec.$1, spec.$2);
      featsCplxRe.add(cx.$1);
      featsCplxIm.add(cx.$2);
      spectraRe.add(spec.$1);
      spectraIm.add(spec.$2);
      frameKind.add(spectraRe.length - 1);
    }
    final int nSpec = spectraRe.length;
    if (nSpec == 0) return Float32List(pcm.length);
    // ---- Model runs (streaming, chunked, GRU state carried).
    final Float32List gainsAll = Float32List(nSpec * nbErb);
    final Float32List coefsAll = Float32List(nSpec * nbDf * 10);
    final Float32List lsnrAll = Float32List(nSpec);
    {
      for (int s0 = 0; s0 < nSpec; s0 += kDfn3ChunkFrames) {
        final int s1 = math.min(s0 + kDfn3ChunkFrames, nSpec);
        final int extEnd = math.min(nSpec, s1 + kDfn3ChunkOverlap);
        final int n = extEnd - s0;
        final int nn = s1 - s0;
        // feat_erb [1,1,n,32], feat_spec [1,2,n,96].
        final Float32List erbIn = Float32List(n * nbErb);
        final Float32List specIn = Float32List(2 * n * nbDf);
        for (int i = 0; i < n; i++) {
          final Float32List f = featsErb[s0 + i];
          erbIn.setRange(i * nbErb, (i + 1) * nbErb, f);
          final Float32List cr = featsCplxRe[s0 + i];
          final Float32List ci = featsCplxIm[s0 + i];
          for (int k = 0; k < nbDf; k++) {
            specIn[i * nbDf + k] = cr[k];
            specIn[n * nbDf + i * nbDf + k] = ci[k];
          }
        }
        final Map<String, Float32List> enc = _runWithState(
          encSession,
          'enc',
          _encGru,
          <String, OrtValue>{
            'feat_erb': _tensor(erbIn, <int>[1, 1, n, nbErb]),
            'feat_spec': _tensor(specIn, <int>[1, 2, n, nbDf]),
          },
          <String>['e0', 'e1', 'e2', 'e3', 'emb', 'c0', 'lsnr'],
        );
        final Float32List? emb = enc['emb'];
        final Float32List? c0 = enc['c0'];
        final Float32List? lsnr = enc['lsnr'];
        final Float32List? e0 = enc['e0'];
        final Float32List? e1 = enc['e1'];
        final Float32List? e2 = enc['e2'];
        final Float32List? e3 = enc['e3'];
        // Any missing model output = the run failed: null so the
        // caller falls back to the old chain (never a half-enhanced
        // file presented as DFN3 output).
        if (emb == null ||
            c0 == null ||
            lsnr == null ||
            e0 == null ||
            e1 == null ||
            e2 == null ||
            e3 == null) {
          return null;
        }
        for (int i = 0; i < nn; i++) {
          lsnrAll[s0 + i] = lsnr[i];
        }
        final Map<String, Float32List> erbDec = _runWithState(
          erbSession,
          'erb_dec',
          _erbGru,
          <String, OrtValue>{
            'emb': _tensor(emb, <int>[1, n, 512]),
            'e3': _tensor(e3, <int>[1, 64, n, 8]),
            'e2': _tensor(e2, <int>[1, 64, n, 8]),
            'e1': _tensor(e1, <int>[1, 64, n, 16]),
            'e0': _tensor(e0, <int>[1, 64, n, 32]),
          },
          <String>['m'],
        );
        final Float32List? m = erbDec['m'];
        if (m == null) return null;
        for (int i = 0; i < nn; i++) {
          gainsAll.setRange(
            (s0 + i) * nbErb,
            (s0 + i + 1) * nbErb,
            m.sublist(i * nbErb, (i + 1) * nbErb),
          );
        }
        final Map<String, Float32List> dfDec = _runWithState(
          dfSession,
          'df_dec',
          _dfGru,
          <String, OrtValue>{
            'emb': _tensor(emb, <int>[1, n, 512]),
            'c0': _tensor(c0, <int>[1, 64, n, 96]),
          },
          <String>['coefs'],
        );
        final Float32List? coefs = dfDec['coefs'];
        if (coefs == null) return null;
        for (int i = 0; i < nn; i++) {
          coefsAll.setRange(
            (s0 + i) * nbDf * 10,
            (s0 + i + 1) * nbDf * 10,
            coefs.sublist(i * nbDf * 10, (i + 1) * nbDf * 10),
          );
        }
      }
    }
    // ---- Pass 2: apply + synthesis, mirroring tract's rolling
    // buffers (gains/coefs for spectrum frame k apply to the
    // spectrum frame k-2; DF replaces bins 0..95).
    final Float32List out = Float32List(nFrames * hop);
    final List<Float32List> rollingYRe = List<Float32List>.generate(
        dfOrder + lookahead, (_) => Float32List(nFreqs));
    final List<Float32List> rollingYIm = List<Float32List>.generate(
        dfOrder + lookahead, (_) => Float32List(nFreqs));
    final List<Float32List> rollingXRe = List<Float32List>.generate(
        math.max(dfOrder, lookahead), (_) => Float32List(nFreqs));
    final List<Float32List> rollingXIm = List<Float32List>.generate(
        math.max(dfOrder, lookahead), (_) => Float32List(nFreqs));
    skipCounter = 0;
    for (int t = 0; t < nFrames; t++) {
      final int k = frameKind[t];
      if (k < 0) continue; // tract: output zeros, no state advance.
      final Float32List specRe = spectraRe[k];
      final Float32List specIm = spectraIm[k];
      // pop front / push back (tract order: pop, analysis, push).
      rollingYRe.removeAt(0);
      rollingYIm.removeAt(0);
      rollingXRe.removeAt(0);
      rollingXIm.removeAt(0);
      rollingYRe.add(Float32List.fromList(specRe));
      rollingYIm.add(Float32List.fromList(specIm));
      rollingXRe.add(Float32List.fromList(specRe));
      rollingXIm.add(Float32List.fromList(specIm));
      final double ls = lsnrAll[k];
      final (bool, bool, bool) stages = _applyStages(ls);
      final bool applyGains = stages.$1;
      final bool applyGainZeros = stages.$2;
      final bool applyDf = stages.$3;
      Float32List? gains;
      if (applyGains) {
        gains = gainsAll.sublist(k * nbErb, (k + 1) * nbErb);
      } else if (applyGainZeros) {
        gains = Float32List(nbErb);
      }
      // apply gains to rolling_y[df_order-1] (= spectrum frame k-2).
      final Float32List enhRe =
          Float32List.fromList(rollingYRe[dfOrder - 1]);
      final Float32List enhIm =
          Float32List.fromList(rollingYIm[dfOrder - 1]);
      if (gains != null) {
        _applyMask(enhRe, enhIm, gains);
        skipCounter = 0;
      } else {
        skipCounter++;
      }
      // DF stage: replace bins 0..95 with the sum over rolling_x.
      if (applyDf) {
        for (int b = 0; b < nbDf; b++) {
          double sr = 0.0, si = 0.0;
          for (int kk = 0; kk < dfOrder; kk++) {
            // coefs[k]: [96,10] -> [96,5] complex (re,im pairs).
            final int cBase = (k * nbDf + b) * 10 + kk * 2;
            final double cr = coefsAll[cBase];
            final double ci = coefsAll[cBase + 1];
            final double xr = rollingXRe[kk][b];
            final double xi = rollingXIm[kk][b];
            sr += xr * cr - xi * ci;
            si += xr * ci + xi * cr;
          }
          enhRe[b] = sr;
          enhIm[b] = si;
        }
      }
      final Float32List frameOut = _synthesis(enhRe, enhIm);
      out.setRange(t * hop, (t + 1) * hop, frameOut);
    }
    return out.sublist(0, pcm.length);
  }

  static OrtValueTensor _tensor(Float32List data, List<int> shape) =>
      OrtValueTensor.createTensorWithDataList(data, shape);
}
