import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/tts_voice.dart';
import 'kokoro_tts_service.dart';
import 'remote_config_service.dart';

/// Result of generating one text chunk.
class GeneratedAudio {
  /// Audio bytes ready to save (WAV for Gemini, MP3 for Edge).
  final Uint8List bytes;
  final String ext; // 'wav' | 'mp3'
  final String model; // proxy-reported model, '' for Edge

  /// True when the Gemini call failed (quota/429) and the generation was
  /// completed with an Edge voice instead.
  final bool fellBackToEdge;

  /// True when an Edge voice was requested but Edge failed (non-200,
  /// empty audio) and the generation was completed with the
  /// same-gender Gemini voice instead (v1.0.11). The audio is then WAV,
  /// not MP3 — callers must use [ext], never assume the format.
  final bool fellBackToGemini;

  const GeneratedAudio({
    required this.bytes,
    required this.ext,
    this.model = '',
    this.fellBackToEdge = false,
    this.fellBackToGemini = false,
  });
}

/// Calls the Nigraan TV TTS proxy — the SAME proxy and voices the website
/// uses (Gemini Aoede/Charon via POST /tts, Edge Asad/Uzma via
/// POST /edge-tts). No API key lives in the app: keys stay server-side
/// in the Worker (adding keys 5–6 later is a Worker secret update, no
/// app rebuild). What the remote config DOES control: the proxy URL,
/// which voices are offered, Gemini vs Edge on/off, coins per minute,
/// daily cap.
class TtsService {
  /// Proxy base URL from the remote config — point the app at a new
  /// proxy without a rebuild. Defaults to the live Worker URL.
  static String get _base =>
      RemoteConfigService.instance.config.tts.proxyUrl;

  /// Max chars per proxy call (≈1 minute of speech per chunk).
  static const int geminiMaxChars = 1500;
  static const int edgeMaxChars = 550;

  /// Kokoro offline Urdu: on-device, no proxy limit; 700 chars per
  /// chunk keeps generation time/memory bounded on the phone.
  static const int kokoroMaxChars = 700;

  /// v1.0.10 — display limit for the character counter (the proxy's
  /// documented per-call limit; chunking stays conservative at
  /// [geminiMaxChars]/[edgeMaxChars] above, so long text auto-splits
  /// into parts even before the counter hits this number).
  static const int geminiDisplayMaxChars = 2000;
  static const int edgeDisplayMaxChars = 600;
  static const int kokoroDisplayMaxChars = 700;

  /// Rough speech rate used for the live cost estimate: ~800 chars
  /// ≈ 1 minute of audio ≈ [CoinsService.coinsPerMinute] coins.
  static const int charsPerMinute = 800;

  /// Display limit for the character counter for [voice].
  static int displayMaxChars(TtsVoice voice) => switch (voice.engine) {
        TtsEngine.gemini => geminiDisplayMaxChars,
        TtsEngine.edge => edgeDisplayMaxChars,
        TtsEngine.kokoro => kokoroDisplayMaxChars,
      };

  /// Auto language detect: text containing Urdu/Arabic-script
  /// characters is Urdu, anything else is English.
  static String detectLanguage(String text) {
    final urdu = RegExp(
      r'[\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]',
    );
    return urdu.hasMatch(text) ? 'ur' : 'en';
  }

  /// Estimated minutes of audio for [text] (chars / [charsPerMinute]).
  static int estimatedMinutes(String text) {
    if (text.trim().isEmpty) return 0;
    return (text.length / charsPerMinute).ceil();
  }

  /// Live cost estimate while typing: chunks the text would split
  /// into × [coinsPerMinute]. Uses the real [chunkText] so the
  /// estimate matches what generation will actually charge.
  static int estimatedCostCoins(
    String text,
    TtsVoice voice,
    int coinsPerMinute,
  ) {
    if (text.trim().isEmpty) return 0;
    return chunkText(text, voice).length * coinsPerMinute;
  }

  /// Voices offered in TTS Studio, from the remote config (voice ids +
  /// engine on/off). Falls back to all four voices when the config is
  /// unreachable (bundled defaults).
  static List<TtsVoice> availableVoices() {
    final cfg = RemoteConfigService.instance.config.tts;
    return TtsVoice.all.where((v) {
      // Kokoro offline voices are always offered: on-device and
      // unlimited, so they are not remote-config gated.
      if (v.engine == TtsEngine.kokoro) return true;
      if (!cfg.voices.contains(v.id)) return false;
      if (v.engine == TtsEngine.gemini && !cfg.geminiEnabled) return false;
      if (v.engine == TtsEngine.edge && !cfg.edgeEnabled) return false;
      return true;
    }).toList();
  }

  /// Same-gender Edge voice used as the Gemini fallback.
  static TtsVoice edgeFallbackFor(TtsVoice geminiVoice) =>
      geminiVoice.gender == 'Male' ? TtsVoice.byId('asad') : TtsVoice.byId('uzma');

  /// Same-gender Gemini voice used when an Edge voice fails (v1.0.11):
  /// Edge Asad (male) -> Gemini Charon, Edge Uzma (female) -> Aoede.
  /// Edge fails deterministically on some short texts (the lone
  /// greeting "Assalam-o-Alaikum" -> 502 / empty audio, Microsoft-side,
  /// verified live 17 Nov 2026) while Gemini speaks the same text fine.
  static TtsVoice geminiFallbackFor(TtsVoice edgeVoice) =>
      edgeVoice.gender == 'Male'
          ? TtsVoice.byId('charon')
          : TtsVoice.byId('aoede');

  /// Split [text] into ~1-minute chunks for [voice].
  /// Splits on sentence boundaries first, then on words for long sentences.
  static List<String> chunkText(String text, TtsVoice voice) {
    final maxChars = switch (voice.engine) {
      TtsEngine.gemini => geminiMaxChars,
      TtsEngine.edge => edgeMaxChars,
      TtsEngine.kokoro => kokoroMaxChars,
    };
    final clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.isEmpty) return [];
    if (clean.length <= maxChars) return [clean];

    final sentences = clean.split(RegExp(r'(?<=[.!?؟۔])\s+'));
    final chunks = <String>[];
    var current = StringBuffer();
    void flush() {
      final s = current.toString().trim();
      if (s.isNotEmpty) chunks.add(s);
      current = StringBuffer();
    }

    for (final sentence in sentences) {
      if (sentence.length > maxChars) {
        // Very long sentence: split on words.
        flush();
        final words = sentence.split(' ');
        for (final word in words) {
          if (current.length + word.length + 1 > maxChars) flush();
          if (current.isNotEmpty) current.write(' ');
          current.write(word);
        }
        flush();
      } else {
        if (current.length + sentence.length + 1 > maxChars) flush();
        if (current.isNotEmpty) current.write(' ');
        current.write(sentence);
      }
    }
    flush();
    return chunks;
  }

  /// Generate audio for ONE chunk of text, with automatic fallback:
  /// if the Gemini endpoint fails (quota/429/any error) the generation
  /// is retried with the same-gender Edge voice (Asad/Uzma) at the
  /// same per-chunk charge. The caller shows a note when
  /// [GeneratedAudio.fellBackToEdge] is true. Throws only when BOTH
  /// engines fail.
  ///
  /// v1.0.11 — the reverse also holds: when an Edge voice is selected
  /// (or Gemini is disabled remotely) and Edge fails or returns empty
  /// audio, the SAME text is retried with the same-gender Gemini voice
  /// (Asad -> Charon, Uzma -> Aoede), silently — [GeneratedAudio.ext]
  /// is then 'wav', not 'mp3'. No extra coin charge either way: TTS
  /// Studio charges per chunk regardless of engine; re-generate /
  /// MP3 conversion are charged in the calling screen (Converter /
  /// My Audio, v1.0.15).
  Future<GeneratedAudio> generateChunkWithFallback(
    String text,
    TtsVoice voice, {
    String lang = 'ur',
  }) async {
    // Kokoro offline: unlimited on-device generation, so there is no
    // Gemini/Edge fallback — errors propagate to the caller.
    if (voice.engine == TtsEngine.kokoro) {
      return _generateKokoro(text, voice);
    }
    final cfg = RemoteConfigService.instance.config.tts;
    final useGemini =
        voice.engine == TtsEngine.gemini && cfg.geminiEnabled;
    if (!useGemini) {
      // Edge voice selected, or Gemini disabled remotely: Edge first,
      // Gemini same-gender voice when Edge fails (v1.0.11).
      final edgeVoice = voice.engine == TtsEngine.edge
          ? voice
          : edgeFallbackFor(voice);
      final gen =
          await _generateEdgeWithGeminiFallback(text, edgeVoice, lang);
      return GeneratedAudio(
        bytes: gen.bytes,
        ext: gen.ext,
        model: gen.model,
        fellBackToEdge: voice.engine == TtsEngine.gemini,
        fellBackToGemini: gen.fellBackToGemini,
      );
    }
    try {
      return await _generateGemini(text, voice, lang);
    } catch (e) {
      // Gemini busy / quota / error -> fall back to the same-gender
      // Edge voice (same per-chunk charge).
      if (!cfg.edgeEnabled) rethrow;
      final edgeVoice = edgeFallbackFor(voice);
      final gen = await _generateEdge(text, edgeVoice);
      return GeneratedAudio(
        bytes: gen.bytes,
        ext: gen.ext,
        fellBackToEdge: true,
      );
    }
  }

  /// Generate audio for ONE chunk. Gemini voices use Gemini only;
  /// Edge voices use Edge first with the silent same-gender Gemini
  /// fallback (v1.0.11 — see [_generateEdgeWithGeminiFallback]).
  Future<GeneratedAudio> generateChunk(
    String text,
    TtsVoice voice, {
    String lang = 'ur',
  }) async {
    if (voice.engine == TtsEngine.kokoro) {
      return _generateKokoro(text, voice);
    }
    if (voice.engine == TtsEngine.gemini) {
      return _generateGemini(text, voice, lang);
    }
    return _generateEdgeWithGeminiFallback(text, voice, lang);
  }

  /// Kokoro offline Urdu: generated entirely on-device (WAV out).
  /// No fallback to Gemini/Edge — errors propagate.
  Future<GeneratedAudio> _generateKokoro(String text, TtsVoice voice) async {
    final bytes = await KokoroTtsService.generateWav(text, voice.apiVoice);
    return GeneratedAudio(bytes: bytes, ext: 'wav', model: 'offline');
  }

  Future<GeneratedAudio> _generateGemini(
    String text,
    TtsVoice voice,
    String lang,
  ) async {
    final res = await http
        .post(
          Uri.parse('$_base/tts'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'text': text, 'voice': voice.apiVoice, 'lang': lang}),
        )
        .timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) {
      throw Exception('TTS failed (${res.statusCode}): ${res.body}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final audioB64 = data['audio'] as String?;
    if (audioB64 == null || audioB64.isEmpty) {
      throw Exception('TTS returned no audio');
    }
    final raw = base64Decode(audioB64);
    final format = data['format'] as String? ?? '';
    // The website does the same: raw PCM (24 kHz) gets a WAV header so
    // normal players can play it; WAV stays as-is.
    if (format == 'pcm24k') {
      return GeneratedAudio(
        bytes: pcmToWav(raw),
        ext: 'wav',
        model: data['model'] as String? ?? '',
      );
    }
    return GeneratedAudio(
      bytes: raw,
      ext: 'wav',
      model: data['model'] as String? ?? '',
    );
  }

  Future<GeneratedAudio> _generateEdge(String text, TtsVoice voice) async {
    final res = await http
        .post(
          Uri.parse('$_base/edge-tts'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'text': text, 'voice': voice.apiVoice}),
        )
        .timeout(const Duration(seconds: 60));
    if (res.statusCode == 429) {
      throw Exception(
        'Daily Edge limit reached (10 minutes/day). Try a Gemini voice or come back tomorrow.',
      );
    }
    if (res.statusCode != 200) {
      throw Exception('Edge TTS failed (${res.statusCode}): ${res.body}');
    }
    // v1.0.11: a 200 with (near-)empty audio is a failure too — Edge
    // returns an empty body for some short texts instead of an error.
    // Anything under 1 KB cannot be real speech; treat it as empty so
    // the Gemini fallback below can save the generation.
    if (res.bodyBytes.length < 1024) {
      throw Exception(
        'Edge TTS returned empty audio (${res.bodyBytes.length} bytes)',
      );
    }
    return GeneratedAudio(bytes: res.bodyBytes, ext: 'mp3');
  }

  /// Edge generation with silent Gemini fallback (v1.0.11): when Edge
  /// fails (non-200, empty/too-short audio, timeout) the SAME text is
  /// retried with the same-gender Gemini voice (Asad -> Charon,
  /// Uzma -> Aoede). Gemini returns WAV, Edge returns MP3 — the caller
  /// must use [GeneratedAudio.ext], never assume MP3. Throws the
  /// ORIGINAL Edge error when Gemini is disabled remotely or also
  /// fails, so the user sees the real reason (e.g. the Edge daily
  /// limit) instead of a confusing Gemini error.
  Future<GeneratedAudio> _generateEdgeWithGeminiFallback(
    String text,
    TtsVoice edgeVoice,
    String lang,
  ) async {
    try {
      return await _generateEdge(text, edgeVoice);
    } catch (edgeError) {
      final cfg = RemoteConfigService.instance.config.tts;
      if (!cfg.geminiEnabled) rethrow;
      final geminiVoice = geminiFallbackFor(edgeVoice);
      try {
        final gen = await _generateGemini(text, geminiVoice, lang);
        return GeneratedAudio(
          bytes: gen.bytes,
          ext: gen.ext,
          model: gen.model,
          fellBackToGemini: true,
        );
      } catch (_) {
        throw edgeError;
      }
    }
  }

  /// Wrap 16-bit mono PCM sampled at 24 kHz in a WAV header.
  /// (Same conversion the nigraantv.xyz website does for Gemini audio.)
  static Uint8List pcmToWav(Uint8List pcm) {
    const sampleRate = 24000;
    const numChannels = 1;
    const bitsPerSample = 16;
    final byteRate = sampleRate * numChannels * bitsPerSample ~/ 8;
    final blockAlign = numChannels * bitsPerSample ~/ 8;
    final dataSize = pcm.length;
    final out = Uint8List(44 + dataSize);
    final d = ByteData.sublistView(out);

    void writeString(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        out[offset + i] = s.codeUnitAt(i);
      }
    }

    writeString(0, 'RIFF');
    d.setUint32(4, 36 + dataSize, Endian.little);
    writeString(8, 'WAVE');
    writeString(12, 'fmt ');
    d.setUint32(16, 16, Endian.little); // Subchunk1Size
    d.setUint16(20, 1, Endian.little); // PCM
    d.setUint16(22, numChannels, Endian.little);
    d.setUint32(24, sampleRate, Endian.little);
    d.setUint32(28, byteRate, Endian.little);
    d.setUint16(32, blockAlign, Endian.little);
    d.setUint16(34, bitsPerSample, Endian.little);
    writeString(36, 'data');
    d.setUint32(40, dataSize, Endian.little);
    out.setRange(44, 44 + dataSize, pcm);
    return out;
  }

  /// On-device cache: same text + voice + lang always returns the same
  /// file, so repeat generations cost no coins and no quota.
  /// v1.0.8: [speed]/[pauseSeconds] (TTS controls) are part of the
  /// key — a 1.25x file must never collide with the 1.0x file.
  static Future<File> cacheFile(
    String text,
    TtsVoice voice,
    String lang,
    String ext, {
    double speed = 1.0,
    double pauseSeconds = 0.0,
  }) async {
    final dir = await getApplicationDocumentsDirectory();
    final cacheDir = Directory('${dir.path}/audio_cache');
    if (!await cacheDir.exists()) await cacheDir.create(recursive: true);
    final controls = (speed - 1.0).abs() < 0.001 && pauseSeconds <= 0
        ? ''
        : '|s${speed.toStringAsFixed(2)}|p${pauseSeconds.toStringAsFixed(1)}';
    final hash = sha256
        .convert(
          utf8.encode(
            '${voice.engine.name}|${voice.id}|$lang|$text$controls',
          ),
        )
        .toString();
    return File('${cacheDir.path}/$hash.$ext');
  }
}
