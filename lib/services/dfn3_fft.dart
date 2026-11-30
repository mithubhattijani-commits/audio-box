/// 960-point complex FFT / real FFT for DeepFilterNet 3.
///
/// DeepFilterNet runs a 48 kHz STFT with FFT size 960 — NOT a power
/// of two (960 = 64 x 15), so a plain radix-2 FFT cannot be used.
/// This module is a Cooley-Tukey FFT factored as 960 = 64 x 15:
///
///   * the 64-point DFTs are iterative radix-2,
///   * the 15-point DFTs are direct (a precomputed 15x15 matrix),
///   * the twiddle factors are the 960 roots of unity.
///
/// Scaling convention (must match libDF / realfft, verified against
/// the official `deep-filter` binary — see dfn3_ref.py):
///   * [fft960] is the UNNORMALIZED forward DFT (gain N).
///   * [irfft960] is the UNNORMALIZED inverse DFT (no 1/N): it is
///     conj(fft(conj(x))). The analysis multiplies the spectrum by
///     wnorm = 1/960 and the synthesis applies the window, so the
///     round-trip gain is exactly 1 with this convention.
///   * [rfft960] returns the first 481 bins of the FFT of real input;
///     [irfft960] rebuilds the full Hermitian spectrum from 481 bins.
///
/// Everything here is pure Dart (no native FFT is available to the
/// app) and is validated by test/dfn3_fft_test.dart against a direct
/// O(N^2) DFT and against the Python reference values.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// 960-point FFT for DeepFilterNet 3 (48 kHz STFT).
class Dfn3Fft {
  Dfn3Fft._();

  static const int n = 960;
  static const int n1 = 64; // radix-2 part
  static const int n2 = 15; // direct-DFT part
  static const int nFreqs = n ~/ 2 + 1; // 481

  // 960 roots of unity: w[k] = exp(-2*pi*i*k/960).
  static final Float32List _wRe = Float32List(n);
  static final Float32List _wIm = Float32List(n);
  // 15-point DFT matrix: dft15[k][m] = exp(-2*pi*i*k*m/15).
  static final Float32List _dft15Re = Float32List(n2 * n2);
  static final Float32List _dft15Im = Float32List(n2 * n2);
  static bool _tablesReady = false;

  static void _ensureTables() {
    if (_tablesReady) return;
    for (int k = 0; k < n; k++) {
      final double a = -2.0 * math.pi * k / n;
      _wRe[k] = math.cos(a);
      _wIm[k] = math.sin(a);
    }
    for (int k = 0; k < n2; k++) {
      for (int m = 0; m < n2; m++) {
        final double a = -2.0 * math.pi * k * m / n2;
        _dft15Re[k * n2 + m] = math.cos(a);
        _dft15Im[k * n2 + m] = math.sin(a);
      }
    }
    _tablesReady = true;
  }

  /// In-place iterative radix-2 FFT of length [len] (power of two)
  /// on the [re]/[im] arrays starting at [off]. Unnormalized.
  static void _fftRadix2(
      Float32List re, Float32List im, int off, int len) {
    // Bit-reversal permutation.
    int j = 0;
    for (int i = 1; i < len; i++) {
      int bit = len >> 1;
      while ((j & bit) != 0) {
        j ^= bit;
        bit >>= 1;
      }
      j |= bit;
      if (i < j) {
        final int a = off + i, b = off + j;
        final double tr = re[a], ti = im[a];
        re[a] = re[b];
        im[a] = im[b];
        re[b] = tr;
        im[b] = ti;
      }
    }
    // Butterflies.
    int size = 2;
    while (size <= len) {
      final int half = size ~/ 2;
      final double step = -2.0 * math.pi / size;
      for (int m = 0; m < half; m++) {
        final double wr = math.cos(step * m);
        final double wi = math.sin(step * m);
        for (int i = m; i < len; i += size) {
          final int a = off + i, b = off + i + half;
          final double xr = re[b] * wr - im[b] * wi;
          final double xi = re[b] * wi + im[b] * wr;
          re[b] = re[a] - xr;
          im[b] = im[a] - xi;
          re[a] = re[a] + xr;
          im[a] = im[a] + xi;
        }
      }
      size *= 2;
    }
  }

  /// In-place 960-point complex FFT (forward, unnormalized).
  /// [re] and [im] are length-960 arrays, overwritten with the
  /// spectrum. Factorisation 960 = 64 x 15 (DIT Cooley-Tukey):
  ///   n  = n1*15 + n2,   k = 64*k2 + k1
  ///   1. 15 DFTs of length 64 over n1 (input stride 15),
  ///   2. twiddle W_960^(n2*k1),
  ///   3. 64 DFTs of length 15 over n2,
  ///   4. output X[64*k2 + k1].
  static void fft960(Float32List re, Float32List im) {
    _ensureTables();
    // E[n2*64 + k1]: the 64-point DFTs (step 1) + twiddles (step 2).
    final Float32List eRe = Float32List(n);
    final Float32List eIm = Float32List(n);
    final Float32List tmpRe = Float32List(n1);
    final Float32List tmpIm = Float32List(n1);
    for (int n2i = 0; n2i < n2; n2i++) {
      // Gather the strided input x[n2 + 15*n1] into tmp.
      for (int n1i = 0; n1i < n1; n1i++) {
        final int idx = n1i * n2 + n2i;
        tmpRe[n1i] = re[idx];
        tmpIm[n1i] = im[idx];
      }
      _fftRadix2(tmpRe, tmpIm, 0, n1);
      // Twiddle + store: E[n2*64 + k1] = tmp[k1] * W_960^(n2*k1).
      final int base = n2i * n1;
      for (int k1 = 0; k1 < n1; k1++) {
        final int w = (n2i * k1) % n;
        final double wr = _wRe[w], wi = _wIm[w];
        final double xr = tmpRe[k1], xi = tmpIm[k1];
        eRe[base + k1] = xr * wr - xi * wi;
        eIm[base + k1] = xr * wi + xi * wr;
      }
    }
    // Step 3: 64 DFTs of length 15 over n2, scattered to X.
    final Float32List tRe = Float32List(n2);
    final Float32List tIm = Float32List(n2);
    for (int k1 = 0; k1 < n1; k1++) {
      // Gather F[n2*64 + k1] for n2 = 0..14 (stride 64).
      for (int n2i = 0; n2i < n2; n2i++) {
        tRe[n2i] = eRe[n2i * n1 + k1];
        tIm[n2i] = eIm[n2i * n1 + k1];
      }
      // Direct 15-point DFT -> X[64*k2 + k1].
      for (int k2 = 0; k2 < n2; k2++) {
        double sr = 0.0, si = 0.0;
        for (int m = 0; m < n2; m++) {
          final double wr = _dft15Re[k2 * n2 + m];
          final double wi = _dft15Im[k2 * n2 + m];
          sr += tRe[m] * wr - tIm[m] * wi;
          si += tRe[m] * wi + tIm[m] * wr;
        }
        re[k2 * n1 + k1] = sr;
        im[k2 * n1 + k1] = si;
      }
    }
  }

  /// Real FFT: [real] is 960 real samples; returns the first 481
  /// bins as (re, im) Float32Lists of length 481.
  static (Float32List, Float32List) rfft960(Float32List real) {
    final Float32List re = Float32List(n);
    final Float32List im = Float32List(n);
    re.setRange(0, n, real);
    fft960(re, im);
    return (re.sublist(0, nFreqs), im.sublist(0, nFreqs));
  }

  /// Inverse real FFT (UNNORMALIZED, matching realfft): [re]/[im]
  /// are the 481 bins; returns 960 real samples. The caller applies
  /// the window / overlap-add and the 1/960 analysis scaling, so
  /// the round-trip gain is 1.
  static Float32List irfft960(Float32List re, Float32List im) {
    // Rebuild the full Hermitian spectrum (960 bins).
    final Float32List fullRe = Float32List(n);
    final Float32List fullIm = Float32List(n);
    for (int k = 0; k < nFreqs; k++) {
      fullRe[k] = re[k];
      fullIm[k] = im[k];
    }
    for (int k = nFreqs; k < n; k++) {
      final int m = n - k; // bins 481..959 mirror bins 479..1
      fullRe[k] = re[m];
      fullIm[k] = -im[m];
    }
    // Inverse = conj(fft(conj(x))) — unnormalized.
    for (int k = 0; k < n; k++) {
      fullIm[k] = -fullIm[k];
    }
    fft960(fullRe, fullIm);
    final Float32List out = Float32List(n);
    for (int k = 0; k < n; k++) {
      out[k] = fullRe[k];
    }
    return out;
  }
}
