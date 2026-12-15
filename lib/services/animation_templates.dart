/// Animation Clips templates + scene parsing (v1.0.23).
///
/// 20 styles in 2 renderer families (15 purane + 5 naye HyperFrames v1.0.25):
/// * flat2d — anthropic, breakdown, dankoe, graph, kurzgesagt,
///   minimal, stick, vox
/// * iso3d (fake-3D / isometric) — lowpoly, map, minecraft,
///   ps2, roblox, sims, zackd
///
/// Templates arrive as JSON in the download-once pack
/// (animation_pack.dart); the bundled copy
/// (animation_templates_data.dart) is the offline fallback so the
/// tool always works even when the pack cannot download.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'animation_templates_data.dart';

enum AnimationFamily { flat2d, iso3d }

/// One animation style template. Colours are 0xAARRGGBB ints.
class AnimationTemplate {
  final String id;
  final String nameEn;
  final String nameUr;
  final AnimationFamily family;
  final String motif; // orbs|steps|lines|chart|planet|dot|stick|
  // collage|mountains|route|blocks|retro|city|house|room|
  // news|waves|paper|orbit|timeline (HyperFrames v1.0.25)
  final int bg;
  final int bg2;
  final int ground;
  final int primary;
  final int secondary;
  final int accent;
  final int ink;
  final String character; // round|stick|capsule|blocky

  /// Poster thumbnail (JPEG bytes) from the downloaded pack;
  /// null for the bundled fallback (UI paints a live thumbnail).
  final Uint8List? posterBytes;

  const AnimationTemplate({
    required this.id,
    required this.nameEn,
    required this.nameUr,
    required this.family,
    required this.motif,
    required this.bg,
    required this.bg2,
    required this.ground,
    required this.primary,
    required this.secondary,
    required this.accent,
    required this.ink,
    required this.character,
    this.posterBytes,
  });

  static int _color(Object? v, int fallback) {
    if (v is int) return v;
    if (v is String) {
      var s = v.trim().replaceFirst('#', '');
      if (s.length == 6) s = 'FF$s';
      return int.tryParse(s, radix: 16) ?? fallback;
    }
    return fallback;
  }

  factory AnimationTemplate.fromJson(Map<String, dynamic> j) {
    Uint8List? poster;
    final b64 = j['posterB64'];
    if (b64 is String && b64.isNotEmpty) {
      try {
        poster = base64Decode(b64);
      } catch (_) {
        poster = null;
      }
    }
    return AnimationTemplate(
      id: (j['id'] ?? '').toString(),
      nameEn: (j['nameEn'] ?? j['id'] ?? '').toString(),
      nameUr: (j['nameUr'] ?? j['nameEn'] ?? '').toString(),
      family: j['family'] == 'iso3d'
          ? AnimationFamily.iso3d
          : AnimationFamily.flat2d,
      motif: (j['motif'] ?? 'orbs').toString(),
      bg: _color(j['bg'], 0xFFF4EFE6),
      bg2: _color(j['bg2'], 0xFFE8DCC8),
      ground: _color(j['ground'], 0xFFD97757),
      primary: _color(j['primary'], 0xFFD97757),
      secondary: _color(j['secondary'], 0xFF3D3929),
      accent: _color(j['accent'], 0xFFE8B04B),
      ink: _color(j['ink'], 0xFF2B2620),
      character: (j['character'] ?? 'round').toString(),
      posterBytes: poster,
    );
  }
}

/// Pack JSON parsing. Returns null on any shape/version problem
/// so callers fall back to the bundled templates.
class AnimationTemplates {
  AnimationTemplates._();

  static const int packVersion = 2;
  static const int expectedCount = 20;

  static const List<String> styleIds = [
    'anthropic',
    'breakdown',
    'dankoe',
    'graph',
    'kurzgesagt',
    'minimal',
    'stick',
    'vox',
    'lowpoly',
    'map',
    'minecraft',
    'ps2',
    'roblox',
    'sims',
    'zackd',
    // HyperFrames naye 5 (v1.0.25)
    'newsroom',
    'neonwave',
    'papercut',
    'spaceorbit',
    'timeline',
  ];

  /// Parse a pack (or bundled) JSON document. [requireVersion]
  /// pins the pack format version; a newer/older pack is rejected
  /// whole rather than half-applied.
  static List<AnimationTemplate>? parsePackJson(
    String json, {
    int requireVersion = packVersion,
  }) {
    try {
      final data = jsonDecode(json);
      if (data is! Map) return null;
      if (data['version'] != requireVersion) return null;
      final raw = data['templates'];
      if (raw is! List || raw.isEmpty) return null;
      final out = <AnimationTemplate>[];
      for (final e in raw) {
        if (e is! Map) return null;
        final t = AnimationTemplate.fromJson(
          e.map((k, v) => MapEntry(k.toString(), v)),
        );
        if (t.id.isEmpty) return null;
        out.add(t);
      }
      // All 20 known styles must be present (order = picker order).
      final byId = {for (final t in out) t.id: t};
      if (!styleIds.every(byId.containsKey)) return null;
      return [for (final id in styleIds) byId[id]!];
    } catch (_) {
      return null;
    }
  }

  /// Bundled fallback templates (always available, no network).
  static List<AnimationTemplate> bundled() =>
      parsePackJson(bundledAnimationTemplatesJson) ?? const [];
}

/// One scene = one spoken sentence with its caption timing.
class AnimationScene {
  final String text;
  final double start; // seconds, clip-relative
  final double duration; // seconds
  const AnimationScene({
    required this.text,
    required this.start,
    required this.duration,
  });
  double get end => start + duration;
}

/// Script → scenes. Deterministic, no AI call: split on Urdu /
/// English sentence enders and newlines, merge tiny fragments,
/// cap scene count/length so a clip stays renderable on a phone.
class AnimationSceneParser {
  AnimationSceneParser._();

  static const int maxScenes = 14;
  static const int maxScriptChars = 1400;
  static const int maxSceneChars = 180;

  static List<String> parseSentences(String script) {
    final clean = script.replaceAll('\r', '\n').trim();
    if (clean.isEmpty) return const [];
    final capped = clean.length > maxScriptChars
        ? clean.substring(0, maxScriptChars)
        : clean;
    // Split keeping sentence enders (Urdu ۔ ؟ and . ! ?).
    final parts = <String>[];
    final buf = StringBuffer();
    for (var i = 0; i < capped.length; i++) {
      final ch = capped[i];
      if (ch == '\n') {
        final s = buf.toString().trim();
        if (s.isNotEmpty) parts.add(s);
        buf.clear();
        continue;
      }
      buf.write(ch);
      if ('۔؟.!?'.contains(ch)) {
        final s = buf.toString().trim();
        if (s.isNotEmpty) parts.add(s);
        buf.clear();
      }
    }
    final tail = buf.toString().trim();
    if (tail.isNotEmpty) parts.add(tail);

    // Merge fragments shorter than 12 chars into the previous
    // scene; split over-long scenes on commas/spaces.
    final merged = <String>[];
    for (final p in parts) {
      if (merged.isNotEmpty && p.length < 12) {
        merged[merged.length - 1] = '${merged.last} $p';
      } else {
        merged.add(p);
      }
    }
    final out = <String>[];
    for (final m in merged) {
      var rest = m;
      while (rest.length > maxSceneChars) {
        var cut = rest.lastIndexOf('،', maxSceneChars);
        if (cut < 40) cut = rest.lastIndexOf(',', maxSceneChars);
        if (cut < 40) cut = rest.lastIndexOf(' ', maxSceneChars);
        if (cut < 40) cut = maxSceneChars;
        out.add(rest.substring(0, cut + 1).trim());
        rest = rest.substring(cut + 1).trim();
      }
      if (rest.isNotEmpty) out.add(rest);
      if (out.length >= maxScenes) break;
    }
    return out.take(maxScenes).toList();
  }

  /// Caption/scene timings from measured per-sentence audio
  /// durations. A small tail pad keeps the last caption readable.
  static List<AnimationScene> timeScenes(
    List<String> sentences,
    List<double> audioSeconds,
  ) {
    final scenes = <AnimationScene>[];
    var t = 0.0;
    for (var i = 0; i < sentences.length; i++) {
      final measured = i < audioSeconds.length ? audioSeconds[i] : 0.0;
      final est = estimateSeconds(sentences[i]);
      final dur = (measured > 0.4 ? measured : est).clamp(1.6, 12.0);
      scenes.add(AnimationScene(text: sentences[i], start: t, duration: dur));
      t += dur;
    }
    return scenes;
  }

  /// Rough Urdu speech estimate (~13 chars/sec) used only when
  /// the audio probe fails.
  static double estimateSeconds(String text) =>
      (text.trim().length / 13).clamp(1.6, 12.0);
}

/// Pricing: modest flat 50 coins per clip (same as one TTS
/// minute), refunded in full if generation/export fails — the
/// clipping tool's spend/refund pattern.
class AnimationPricing {
  AnimationPricing._();
  static const int costCoins = 50;
  static const String spendReason = 'animation_clip';
  static const String refundReason = 'animation_clip_refund';
}

/// Spend-then-work with automatic refund on failure. The spend /
/// refund callbacks are injected so the logic is unit-testable
/// without a CoinsService.
class AnimationClipCharger {
  final Future<bool> Function(int cost, String reason) spend;
  final Future<void> Function(int amount, String reason) refund;
  const AnimationClipCharger({required this.spend, required this.refund});

  /// Throws [StateError]('insufficient') when the spend fails
  /// (no refund in that case — nothing was taken). Any error
  /// from [work] refunds the full cost, then rethrows.
  Future<T> run<T>(Future<T> Function() work) async {
    final ok = await spend(
      AnimationPricing.costCoins,
      AnimationPricing.spendReason,
    );
    if (!ok) throw StateError('insufficient');
    try {
      return await work();
    } catch (_) {
      await refund(AnimationPricing.costCoins, AnimationPricing.refundReason);
      rethrow;
    }
  }
}
