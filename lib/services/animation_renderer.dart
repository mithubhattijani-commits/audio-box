/// Deterministic Dart renderer for Animation Clips (v1.0.23).
///
/// One generic [CustomPainter] drives all 20 styles from their
/// template (palette + motif + character): two families —
/// flat 2D and fake-3D/isometric. The same painter renders the
/// in-app preview, the style-picker thumbnails and every export
/// frame (720×1280), so what the user previews is what exports.
///
/// Deterministic: decoration comes from a seeded RNG keyed by
/// style + scene index — frame N always looks the same, no
/// flicker between preview and export.
library;

import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'animation_scene_director.dart';
import 'animation_templates.dart';
import 'caption_styles.dart';

/// Export canvas (9:16 vertical).
const int animationWidth = 720;
const int animationHeight = 1280;
const int animationFps = 24;

/// Everything needed to paint one frame.
class AnimationFrame {
  final AnimationTemplate template;
  final int sceneIndex;
  final int sceneCount;

  /// 0..1 progress inside the current scene.
  final double sceneProgress;

  /// Seconds since clip start (drives idle motion).
  final double timeSeconds;

  /// Caption text for this scene (Urdu), '' = no caption.
  final String caption;

  const AnimationFrame({
    required this.template,
    required this.sceneIndex,
    required this.sceneCount,
    required this.sceneProgress,
    required this.timeSeconds,
    required this.caption,
  });
}

class AnimationPainter extends CustomPainter {
  final AnimationFrame frame;
  const AnimationPainter(this.frame);

  @override
  void paint(Canvas canvas, Size size) =>
      paintAnimationFrame(canvas, size, frame);

  @override
  bool shouldRepaint(AnimationPainter old) =>
      old.frame.timeSeconds != frame.timeSeconds ||
      old.frame.template.id != frame.template.id ||
      old.frame.caption != frame.caption ||
      old.frame.sceneIndex != frame.sceneIndex;
}

/// Paint [frame] into [size] (any aspect; designed for 9:16,
/// scaled from a 720×1280 design space).
void paintAnimationFrame(Canvas canvas, Size size, AnimationFrame frame) {
  final t = frame.template;
  final s = size.width / animationWidth;
  canvas.save();
  canvas.scale(s);
  const w = animationWidth * 1.0;
  const h = animationHeight * 1.0;
  final rng = Random(t.id.hashCode ^ (frame.sceneIndex * 7919));
  final time = frame.timeSeconds;
  final p = frame.sceneProgress.clamp(0.0, 1.0);
  // Scene entrance: elements ease in over the first 18%.
  final enter = Curves.easeOutCubic.transform((p / 0.18).clamp(0.0, 1.0));

  // Text-matched direction: same painter for preview + export, so
  // the character acts out the caption identically in both.
  final direction = AnimationSceneDirector.direct(
    frame.caption,
    frame.sceneIndex,
  );

  // Variant camera: slight zoom + slow push-in over the scene
  // (caption band + progress dots stay unzoomed below).
  final zoom = 1.0 + (direction.variant % 3) * 0.03 + p * 0.02;
  canvas.save();
  canvas.translate(w / 2, h * 0.44);
  canvas.scale(zoom);
  canvas.translate(-w / 2, -h * 0.44);

  // Background gradient (oversized so the zoom never shows edges).
  final bgPaint = Paint()
    ..shader = ui.Gradient.linear(const Offset(0, 0), const Offset(0, h), [
      Color(t.bg),
      Color(t.bg2),
    ]);
  canvas.drawRect(const Rect.fromLTWH(-60, -60, w + 120, h + 120), bgPaint);

  const flatMotifs = {
    'whiteboard',
    'stickmeme',
    'retrotv',
    'paperstop',
    'sticknight',
  };
  if (t.family == AnimationFamily.iso3d && !flatMotifs.contains(t.motif)) {
    _paintIso(canvas, t, rng, time, enter, direction);
  } else {
    _paintFlat(canvas, t, rng, time, enter, direction);
  }
  canvas.restore();

  // Progress dots (scene i of n), top centre.
  if (frame.sceneCount > 1) {
    final totalW = frame.sceneCount * 22.0;
    for (var i = 0; i < frame.sceneCount; i++) {
      final cx = w / 2 - totalW / 2 + i * 22 + 11;
      canvas.drawCircle(
        Offset(cx, 54),
        i == frame.sceneIndex ? 8 : 5,
        Paint()
          ..color = Color(t.ink)
              .withValues(alpha: i == frame.sceneIndex ? 0.9 : 0.35),
      );
    }
  }

  _paintCaption(canvas, frame);
  canvas.restore();
}

// ---------------------------------------------------------------- flat 2D

void _paintFlat(
  Canvas canvas,
  AnimationTemplate t,
  Random rng,
  double time,
  double enter,
  AnimationDirection direction,
) {
  const w = animationWidth * 1.0;
  const h = animationHeight * 1.0;
  final primary = Color(t.primary);
  final secondary = Color(t.secondary);
  final accent = Color(t.accent);

  if (t.motif == 'sticknight') {
    canvas.drawRect(
      const Rect.fromLTWH(-60, -60, w + 120, h + 120),
      Paint()..color = const Color(0xFF060B26).withValues(alpha: 0.55),
    );
  }

  // Seeded background decorations (orbs / lines / collage blocks).
  for (var i = 0; i < 14; i++) {
    final x = rng.nextDouble() * w;
    final y = rng.nextDouble() * h * 0.62;
    final r = 14 + rng.nextDouble() * 54;
    final drift = sin(time * 0.7 + i * 1.7) * 8;
    final color = [
      primary,
      secondary,
      accent,
    ][i % 3].withValues(alpha: 0.10 + rng.nextDouble() * 0.12);
    if (t.motif == 'collage' ||
        t.motif == 'steps' ||
        t.motif == 'stickmeme' ||
        t.motif == 'paperstop') {
      canvas.save();
      canvas.translate(x, y + drift);
      canvas.rotate((rng.nextDouble() - 0.5) * 0.5);
      canvas.drawRect(
        Rect.fromCenter(center: Offset.zero, width: r * 2, height: r * 1.2),
        Paint()..color = color,
      );
      canvas.restore();
    } else if (t.motif == 'lines') {
      canvas.drawLine(
        Offset(x - r, y + drift),
        Offset(x + r, y + drift),
        Paint()
          ..color = color
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round,
      );
    } else {
      canvas.drawCircle(Offset(x, y + drift), r, Paint()..color = color);
    }
  }

  // Motif hero element (upper-middle), scaled in on scene enter.
  final hero = Offset(w / 2, h * 0.34);
  canvas.save();
  canvas.translate(hero.dx, hero.dy);
  canvas.scale(0.6 + 0.4 * enter);
  canvas.translate(-hero.dx, -hero.dy);
  switch (t.motif) {
    case 'chart':
      _motifChart(canvas, t, hero, time);
    case 'planet':
      _motifPlanet(canvas, t, hero, time);
    case 'steps':
      _motifSteps(canvas, t, hero);
    case 'dot':
      canvas.drawCircle(hero, 46 + sin(time * 2) * 6, Paint()..color = accent);
      canvas.drawCircle(
        hero,
        92,
        Paint()
          ..color = primary.withValues(alpha: 0.25)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4,
      );
    case 'collage':
      _motifCollage(canvas, t, hero, rng);
    case 'news':
      _motifNews(canvas, t, hero, time);
    case 'waves':
      _motifWaves(canvas, t, hero, time);
    case 'paper':
      _motifPaper(canvas, t, hero, time);
    case 'orbit':
      _motifOrbit(canvas, t, hero, time);
    case 'timeline':
      _motifTimeline(canvas, t, hero, time);
    case 'whiteboard':
      _motifWhiteboard(canvas, t, hero, time);
    case 'stickmeme':
      _motifStickMeme(canvas, t, hero, time);
    case 'retrotv':
      _motifRetroTv(canvas, t, hero, time);
    case 'paperstop':
      _motifPaperStop(canvas, t, hero, time);
    case 'sticknight':
      _motifStickNight(canvas, t, hero, time);
    default: // orbs, lines, stick
      final outlineOnly = t.motif == 'stick' || t.motif == 'lines';
      canvas.drawCircle(
        hero + const Offset(-90, 10),
        78,
        Paint()
          ..color = primary.withValues(alpha: outlineOnly ? 0.55 : 0.85)
          ..style = outlineOnly ? PaintingStyle.stroke : PaintingStyle.fill
          ..strokeWidth = 7,
      );
      canvas.drawCircle(
        hero + const Offset(84, -34),
        54,
        Paint()..color = accent.withValues(alpha: 0.9),
      );
      canvas.drawCircle(
        hero + const Offset(30, 66),
        36,
        Paint()..color = secondary.withValues(alpha: 0.8),
      );
  }
  canvas.restore();

  // Ground hills + band.
  final groundY = h * 0.66;
  final hill = Path()
    ..moveTo(0, groundY + 40)
    ..quadraticBezierTo(w * 0.3, groundY - 70, w * 0.55, groundY + 10)
    ..quadraticBezierTo(w * 0.8, groundY + 70, w, groundY)
    ..lineTo(w, h)
    ..lineTo(0, h)
    ..close();
  canvas.drawPath(hill, Paint()..color = Color(t.ground));

  if (t.motif == 'sticknight') {
    // Neon ground: glowing horizon + perspective grid.
    final neon = Paint()
      ..color = accent
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(0, groundY + 58),
      Offset(w, groundY + 58),
      Paint()
        ..color = accent.withValues(alpha: 0.35)
        ..strokeWidth = 18,
    );
    canvas.drawLine(Offset(0, groundY + 58), Offset(w, groundY + 58), neon);
    for (var i = 1; i <= 4; i++) {
      final y = groundY + 58 + i * i * 16.0;
      canvas.drawLine(
        Offset(0, y),
        Offset(w, y),
        Paint()
          ..color = primary.withValues(alpha: 0.5)
          ..strokeWidth = 3,
      );
    }
    for (var i = -4; i <= 4; i++) {
      canvas.drawLine(
        Offset(w / 2 + i * 46, groundY + 58),
        Offset(w / 2 + i * 150, h),
        Paint()
          ..color = primary.withValues(alpha: 0.4)
          ..strokeWidth = 3,
      );
    }
  }

  // Variant entry: 0 from left, 1 from right, 2 centre pop,
  // 3 rises from below. Ends centre-frame either way.
  final v = direction.variant % 4;
  final cx = switch (v) {
    0 => w * (0.16 + 0.34 * enter),
    1 => w * (0.84 - 0.34 * enter),
    _ => w / 2,
  };
  final riseY = v == 3 ? (1 - enter) * 150 : 0.0;
  final charScale = v == 2 ? 0.55 + 0.45 * enter : 1.0;
  final lively = switch (direction.action) {
    AnimationAction.sleep ||
    AnimationAction.sad ||
    AnimationAction.think => 0.25,
    _ => 1.0,
  };
  final bob = sin(time * 6).abs() * -12 * lively;
  _paintCharacter(
    canvas,
    t,
    Offset(cx, groundY + 56 + bob + riseY),
    charScale,
    time,
    direction,
  );

  if (t.motif == 'retrotv') {
    // Faint CRT scanlines over the whole scene.
    final scan = Paint()..color = Colors.black.withValues(alpha: 0.06);
    for (var y = 0.0; y < h; y += 9) {
      canvas.drawRect(Rect.fromLTWH(0, y, w, 3), scan);
    }
  }
}

// ------------------------------------------------- HyperFrames v1.0.25
void _motifNews(Canvas canvas, AnimationTemplate t, Offset c, double time) {
  // Breaking-news banner bars + live dot.
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: c + const Offset(0, -70),
        width: 520,
        height: 120,
      ),
      const Radius.circular(18),
    ),
    Paint()..color = Color(t.primary),
  );
  canvas.drawCircle(
    c + Offset(-210, -70),
    22 + sin(time * 4).abs() * 6,
    Paint()..color = Colors.white,
  );
  for (var i = 0; i < 3; i++) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(c.dx - 250, c.dy + 20 + i * 62, 500 - i * 90, 34),
        const Radius.circular(10),
      ),
      Paint()
        ..color = Color(i == 1 ? t.accent : t.secondary).withValues(alpha: 0.9),
    );
  }
}

void _motifWaves(Canvas canvas, AnimationTemplate t, Offset c, double time) {
  for (var k = 0; k < 4; k++) {
    final path = Path();
    for (var x = -300.0; x <= 300; x += 12) {
      final y = c.dy - 120 + k * 78 + sin(x / 62 + time * 2.2 + k) * 34;
      if (x == -300) {
        path.moveTo(c.dx + x, y);
      } else {
        path.lineTo(c.dx + x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = Color([t.primary, t.secondary, t.accent, t.primary][k])
        ..style = PaintingStyle.stroke
        ..strokeWidth = 13
        ..strokeCap = StrokeCap.round,
    );
  }
}

void _motifPaper(Canvas canvas, AnimationTemplate t, Offset c, double time) {
  // Layered torn-paper sheets.
  final cols = [t.secondary, t.accent, t.primary];
  for (var i = 0; i < 3; i++) {
    canvas.save();
    canvas.translate(c.dx, c.dy - 40 + i * 26);
    canvas.rotate((i - 1) * 0.10 + sin(time + i) * 0.02);
    final w = 470.0 - i * 60;
    final path = Path()
      ..moveTo(-w / 2, -110)
      ..lineTo(w / 2, -90)
      ..lineTo(w / 2 - 26, 110)
      ..lineTo(-w / 2 + 20, 92)
      ..close();
    canvas.drawPath(
      path,
      Paint()..color = Color(cols[i]).withValues(alpha: 0.92),
    );
    canvas.restore();
  }
  canvas.drawCircle(
    c + const Offset(150, -150),
    52,
    Paint()..color = Color(t.accent),
  );
}

void _motifOrbit(Canvas canvas, AnimationTemplate t, Offset c, double time) {
  canvas.drawCircle(c, 86, Paint()..color = Color(t.primary));
  canvas.drawCircle(
    c + const Offset(-26, -22),
    26,
    Paint()..color = Color(t.accent),
  );
  for (var i = 0; i < 3; i++) {
    final r = 150.0 + i * 62;
    canvas.drawOval(
      Rect.fromCenter(center: c, width: r * 2, height: r * 0.86),
      Paint()
        ..color = Color(i == 1 ? t.accent : t.secondary).withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7,
    );
    final a = time * (0.9 - i * 0.18) + i * 2.1;
    canvas.drawCircle(
      c + Offset(cos(a) * r, sin(a) * r * 0.43),
      17,
      Paint()..color = Color(i == 1 ? t.accent : t.secondary),
    );
  }
}

void _motifTimeline(Canvas canvas, AnimationTemplate t, Offset c, double time) {
  final top = c.dy - 230;
  canvas.drawLine(
    Offset(c.dx, top),
    Offset(c.dx, top + 460),
    Paint()
      ..color = Color(t.primary).withValues(alpha: 0.55)
      ..strokeWidth = 9
      ..strokeCap = StrokeCap.round,
  );
  final cols = [t.primary, t.secondary, t.accent, t.primary];
  for (var i = 0; i < 4; i++) {
    final y = top + 30 + i * 132;
    final pulse = 1 + sin(time * 3 + i).abs() * 0.18;
    canvas.drawCircle(
      Offset(c.dx, y),
      27 * pulse,
      Paint()..color = Color(cols[i]),
    );
    canvas.drawCircle(Offset(c.dx, y), 11, Paint()..color = Colors.white);
    final left = i.isEven;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(left ? c.dx - 285 : c.dx + 55, y - 34, 230, 68),
        const Radius.circular(16),
      ),
      Paint()..color = Color(cols[i]).withValues(alpha: 0.88),
    );
  }
}

void _motifChart(Canvas canvas, AnimationTemplate t, Offset c, double time) {
  final base = c.dy + 150;
  final heights = [90.0, 150.0, 120.0, 210.0, 280.0];
  for (var i = 0; i < heights.length; i++) {
    final grow = (0.4 + 0.6 * ((time * 0.5 + i * 0.18) % 1.4).clamp(0.0, 1.0));
    final bh = heights[i] * grow;
    final x = c.dx - 220 + i * 104;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(x, base - bh, 72, bh),
        const Radius.circular(10),
      ),
      Paint()..color = Color(i == heights.length - 1 ? t.accent : t.primary),
    );
  }
  // Trend arrow.
  final arrow = Paint()
    ..color = Color(t.secondary)
    ..strokeWidth = 12
    ..strokeCap = StrokeCap.round;
  canvas.drawLine(
    Offset(c.dx - 210, base - 120),
    Offset(c.dx + 190, base - 320),
    arrow,
  );
  canvas.drawLine(
    Offset(c.dx + 190, base - 320),
    Offset(c.dx + 128, base - 312),
    arrow,
  );
  canvas.drawLine(
    Offset(c.dx + 190, base - 320),
    Offset(c.dx + 182, base - 258),
    arrow,
  );
}

void _motifPlanet(Canvas canvas, AnimationTemplate t, Offset c, double time) {
  // Stars.
  final rng = Random(42);
  for (var i = 0; i < 40; i++) {
    canvas.drawCircle(
      Offset(rng.nextDouble() * animationWidth, rng.nextDouble() * 700),
      2 + rng.nextDouble() * 3,
      Paint()..color = Colors.white.withValues(alpha: 0.7),
    );
  }
  canvas.drawCircle(c, 150, Paint()..color = Color(t.primary));
  canvas.drawCircle(
    c + const Offset(-52, -40),
    34,
    Paint()..color = Color(t.accent).withValues(alpha: 0.8),
  );
  canvas.drawCircle(
    c + const Offset(64, 52),
    24,
    Paint()..color = Color(t.secondary).withValues(alpha: 0.8),
  );
  // Orbit ring + moon.
  canvas.save();
  canvas.translate(c.dx, c.dy);
  canvas.rotate(-0.32);
  canvas.drawOval(
    Rect.fromCenter(center: Offset.zero, width: 520, height: 150),
    Paint()
      ..color = Colors.white.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7,
  );
  final a = time * 0.9;
  canvas.drawCircle(
    Offset(cos(a) * 260, sin(a) * 75),
    26,
    Paint()..color = Color(t.secondary),
  );
  canvas.restore();
}

void _motifSteps(Canvas canvas, AnimationTemplate t, Offset c) {
  for (var i = 0; i < 4; i++) {
    final x = c.dx - 240 + i * 128;
    final y = c.dy + 150 - i * 92;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, 116, 64),
        const Radius.circular(12),
      ),
      Paint()..color = Color([t.secondary, t.primary, t.accent, t.primary][i]),
    );
    _drawNumber(canvas, '${i + 1}', Offset(x + 58, y + 32), Color(t.bg));
  }
}

void _motifCollage(Canvas canvas, AnimationTemplate t, Offset c, Random rng) {
  final cols = [t.primary, t.secondary, t.accent, t.ground];
  for (var i = 0; i < 7; i++) {
    canvas.save();
    canvas.translate(
      c.dx + (rng.nextDouble() - 0.5) * 380,
      c.dy + (rng.nextDouble() - 0.5) * 300,
    );
    canvas.rotate((rng.nextDouble() - 0.5) * 0.7);
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset.zero,
        width: 120 + rng.nextDouble() * 150,
        height: 80 + rng.nextDouble() * 110,
      ),
      Paint()..color = Color(cols[i % cols.length]).withValues(alpha: 0.9),
    );
    canvas.restore();
  }
}

void _drawNumber(Canvas canvas, String text, Offset center, Color color) {
  final tp = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(color: color, fontSize: 40, fontWeight: FontWeight.w900),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
}

// ---------------------------------------------------------------- iso 3D

/// Isometric projection of a ground-plane point.
Offset _iso(double x, double y, double z, Offset origin, double tile) {
  return Offset(
    origin.dx + (x - y) * tile * 0.866,
    origin.dy + (x + y) * tile * 0.5 - z * tile,
  );
}

void _isoCube(
  Canvas canvas,
  Offset origin,
  double tile,
  double x,
  double y,
  double z,
  double size,
  Color top,
  Color left,
  Color right,
) {
  final s = size;
  final p000 = _iso(x, y, z + s, origin, tile);
  final p100 = _iso(x + s, y, z + s, origin, tile);
  final p110 = _iso(x + s, y + s, z + s, origin, tile);
  final p010 = _iso(x, y + s, z + s, origin, tile);
  final p101 = _iso(x + s, y, z, origin, tile);
  final p111 = _iso(x + s, y + s, z, origin, tile);
  final p011 = _iso(x, y + s, z, origin, tile);
  void face(List<Offset> pts, Color c) {
    final path = Path()..moveTo(pts[0].dx, pts[0].dy);
    for (final pt in pts.skip(1)) {
      path.lineTo(pt.dx, pt.dy);
    }
    path.close();
    canvas.drawPath(path, Paint()..color = c);
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.14)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  face([p010, p110, p111, p011], left);
  face([p100, p110, p111, p101], right);
  face([p000, p100, p110, p010], top);
}

Color _shade(Color c, double f) => Color.fromARGB(
  255,
  (c.r * 255 * f).clamp(0, 255).round(),
  (c.g * 255 * f).clamp(0, 255).round(),
  (c.b * 255 * f).clamp(0, 255).round(),
);

void _paintIso(
  Canvas canvas,
  AnimationTemplate t,
  Random rng,
  double time,
  double enter,
  AnimationDirection direction,
) {
  const w = animationWidth * 1.0;
  const h = animationHeight * 1.0;
  final primary = Color(t.primary);
  final secondary = Color(t.secondary);
  final accent = Color(t.accent);
  final ground = Color(t.ground);

  // Sky decorations: sun/moon + drifting blocks/clouds.
  canvas.drawCircle(
    Offset(w * 0.8, h * 0.13),
    58,
    Paint()..color = accent.withValues(alpha: 0.95),
  );
  for (var i = 0; i < 6; i++) {
    final x = ((rng.nextDouble() * w + time * (10 + i * 4)) % (w + 160)) - 80;
    final y = 90 + rng.nextDouble() * 300;
    if (t.motif == 'blocks' || t.motif == 'retro' || t.motif == 'city') {
      canvas.drawRect(
        Rect.fromLTWH(x, y, 74, 34),
        Paint()..color = Colors.white.withValues(alpha: 0.85),
      );
      canvas.drawRect(
        Rect.fromLTWH(x + 16, y - 20, 44, 24),
        Paint()..color = Colors.white.withValues(alpha: 0.85),
      );
    } else {
      canvas.drawOval(
        Rect.fromLTWH(x, y, 110, 40),
        Paint()..color = Colors.white.withValues(alpha: 0.8),
      );
    }
  }

  const tile = 62.0;
  final origin = Offset(w / 2, h * 0.34);
  const grid = 6;
  // Ground tiles (checker shading), back to front.
  for (var gy = 0; gy < grid; gy++) {
    for (var gx = 0; gx < grid; gx++) {
      final lift = t.motif == 'mountains'
          ? (sin(gx * 1.3) + cos(gy * 1.1)).abs() * 0.35
          : 0.0;
      _isoCube(
        canvas,
        origin,
        tile,
        gx - grid / 2,
        gy - grid / 2,
        -0.55 + lift,
        1,
        _shade(ground, (gx + gy).isEven ? 1.06 : 0.94),
        _shade(ground, 0.72),
        _shade(ground, 0.84),
      );
    }
  }

  // Motif structures on the island.
  final rise = enter; // structures grow in
  void stack(double x, double y, int n, Color c) {
    for (var i = 0; i < n; i++) {
      if (rise * n < i + 0.4) break;
      _isoCube(
        canvas,
        origin,
        tile,
        x,
        y,
        i.toDouble(),
        1,
        _shade(c, 1.12),
        _shade(c, 0.7),
        _shade(c, 0.86),
      );
    }
  }

  switch (t.motif) {
    case 'blocks': // minecraft: tree + dirt/grass stacks
      stack(-2.4, -1.4, 2, primary);
      stack(-2.4, -1.4, 3, secondary);
      stack(1.6, -2.2, 3, primary);
      stack(2.2, 0.6, 1, accent);
      stack(-0.6, -2.6, 4, secondary);
    case 'city': // roblox: blocky towers
      stack(-2.6, -2.0, 4, secondary);
      stack(-1.2, -2.6, 6, accent);
      stack(1.4, -2.4, 5, primary);
      stack(2.4, -0.8, 3, secondary);
    case 'house': // sims: house body + roof + plumbob
      stack(-1.6, -1.8, 2, secondary);
      stack(-0.6, -1.8, 2, secondary);
      stack(-1.6, -0.8, 2, secondary);
      stack(-0.6, -0.8, 2, secondary);
      _isoCube(
        canvas,
        origin,
        tile,
        -1.7,
        -1.9,
        2,
        2.2,
        _shade(accent, 1.1),
        _shade(accent, 0.7),
        _shade(accent, 0.86),
      );
      // Plumbob diamond above the character.
      final pb = _iso(1.3, 1.0, 3.1 + sin(time * 2.4) * 0.18, origin, tile);
      final diamond = Path()
        ..moveTo(pb.dx, pb.dy - 44)
        ..lineTo(pb.dx + 26, pb.dy)
        ..lineTo(pb.dx, pb.dy + 44)
        ..lineTo(pb.dx - 26, pb.dy)
        ..close();
      canvas.drawPath(diamond, Paint()..color = const Color(0xFF35D461));
    case 'route': // map: dashed route + pins
      final pts = [
        _iso(-2.6, 2.2, 0.15, origin, tile),
        _iso(-1.2, 0.6, 0.15, origin, tile),
        _iso(0.4, 1.2, 0.15, origin, tile),
        _iso(1.8, -0.6, 0.15, origin, tile),
        _iso(2.6, -2.2, 0.15, origin, tile),
      ];
      final routePaint = Paint()
        ..color = primary
        ..strokeWidth = 10
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i < pts.length - 1; i++) {
        final a = pts[i];
        final b = pts[i + 1];
        for (var d = 0.0; d < 1; d += 0.16) {
          canvas.drawLine(
            Offset.lerp(a, b, d)!,
            Offset.lerp(a, b, min(d + 0.08, 1))!,
            routePaint,
          );
        }
      }
      for (final pt in [pts.first, pts.last]) {
        canvas.drawCircle(
          pt + const Offset(0, -56),
          30,
          Paint()..color = primary,
        );
        canvas.drawCircle(
          pt + const Offset(0, -56),
          13,
          Paint()..color = Colors.white,
        );
        final pin = Path()
          ..moveTo(pt.dx - 18, pt.dy - 38)
          ..lineTo(pt.dx + 18, pt.dy - 38)
          ..lineTo(pt.dx, pt.dy)
          ..close();
        canvas.drawPath(pin, Paint()..color = primary);
      }
      stack(-2.8, -2.4, 2, accent);
      stack(2.0, 1.8, 2, secondary);
    case 'mountains': // lowpoly peaks + trees
      for (final (x, y, n) in [
        (-2.6, -2.2, 4),
        (-1.2, -2.8, 6),
        (0.6, -2.6, 5),
        (2.2, -1.8, 3),
      ]) {
        stack(x, y, n, secondary);
        _isoCube(
          canvas,
          origin,
          tile,
          x + 0.18,
          y + 0.18,
          n.toDouble(),
          0.64,
          Colors.white,
          const Color(0xFFDDE8EE),
          const Color(0xFFEEF5F9),
        );
      }
      stack(-2.2, 1.6, 2, primary);
      stack(2.4, 1.4, 2, primary);
    case 'retro': // ps2: neon pillars + grid glow
      stack(-2.6, -2.2, 5, primary);
      stack(2.2, -2.4, 4, secondary);
      stack(-0.4, -2.8, 6, accent);
      stack(1.2, 2.0, 2, primary);
    default: // room (zackd): furniture blocks
      stack(-2.4, -2.0, 3, secondary); // shelf
      stack(1.8, -2.2, 1, primary); // desk
      stack(2.2, -1.2, 1, accent); // chair
      stack(-2.6, 1.4, 1, accent); // sofa
      stack(-1.6, 1.4, 1, accent);
  }

  // Character on the island; variant picks the entry side.
  final hop = sin(time * 5).abs() * -16;
  final v = direction.variant % 4;
  final entryOff = switch (v) {
    0 => Offset(-(1 - enter) * 220, 0),
    1 => Offset((1 - enter) * 220, 0),
    3 => Offset(0, (1 - enter) * 130),
    _ => Offset.zero,
  };
  final feet = _iso(0.9, 1.1, 0, origin, tile) + Offset(0, hop) + entryOff;
  _paintCharacter(
    canvas,
    t,
    feet,
    v == 2 ? 0.92 * (0.6 + 0.4 * enter) : 0.92,
    time,
    direction,
  );
}

// ------------------------------------------------------ new motifs

void _motifWhiteboard(
  Canvas canvas,
  AnimationTemplate t,
  Offset c,
  double time,
) {
  final ink = Color(t.ink);
  final board = Rect.fromCenter(center: c, width: 560, height: 400);
  // Frame + board + tray.
  canvas.drawRRect(
    RRect.fromRectAndRadius(board.inflate(16), const Radius.circular(22)),
    Paint()..color = Color(t.primary),
  );
  canvas.drawRRect(
    RRect.fromRectAndRadius(board, const Radius.circular(14)),
    Paint()..color = Colors.white,
  );
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromLTWH(c.dx - 200, board.bottom + 18, 400, 20),
      const Radius.circular(10),
    ),
    Paint()..color = Color(t.secondary),
  );
  // Marker resting on the tray.
  canvas.save();
  canvas.translate(c.dx + 90, board.bottom + 28);
  canvas.rotate(-0.06);
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      const Rect.fromLTWH(-70, -9, 140, 18),
      const Radius.circular(9),
    ),
    Paint()..color = Color(t.accent),
  );
  canvas.drawRect(const Rect.fromLTWH(52, -9, 18, 18), Paint()..color = ink);
  canvas.restore();
  // Marker scribble lines being written (grow with time, loop).
  final cols = [Color(t.primary), Color(t.accent), Color(t.secondary)];
  for (var row = 0; row < 3; row++) {
    final y = board.top + 78 + row * 86.0;
    final grow = ((time * 0.45 + row * 0.33) % 1.25).clamp(0.0, 1.0);
    final path = Path()..moveTo(board.left + 52, y);
    for (var x = 0.0; x <= 380 * grow; x += 16) {
      path.lineTo(board.left + 52 + x, y + sin(x / 34 + row * 2) * 11);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = cols[row]
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..strokeCap = StrokeCap.round,
    );
    // Bullet dot per row.
    canvas.drawCircle(
      Offset(board.left + 34, y),
      9,
      Paint()..color = cols[row],
    );
  }
  // Circled check, bottom-right of the board.
  final checkC = Offset(board.right - 78, board.bottom - 72);
  canvas.drawCircle(
    checkC,
    42,
    Paint()
      ..color = Color(t.accent)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9,
  );
  final tick = Paint()
    ..color = Color(t.accent)
    ..strokeWidth = 11
    ..strokeCap = StrokeCap.round;
  canvas.drawLine(
    checkC + const Offset(-20, 0),
    checkC + const Offset(-5, 16),
    tick,
  );
  canvas.drawLine(
    checkC + const Offset(-5, 16),
    checkC + const Offset(24, -18),
    tick,
  );
  // Magnets.
  for (final (dx, col) in [(-250.0, t.accent), (250.0, t.secondary)]) {
    canvas.drawCircle(c + Offset(dx, -178), 15, Paint()..color = Color(col));
  }
}

void _motifStickMeme(
  Canvas canvas,
  AnimationTemplate t,
  Offset c,
  double time,
) {
  final ink = Color(t.ink);
  // Burst star behind the panels.
  final burst = Path();
  for (var i = 0; i < 24; i++) {
    final a = i * pi / 12 + sin(time * 1.6) * 0.05;
    final r = i.isEven ? 300.0 : 218.0;
    final pt = c + Offset(cos(a) * r, sin(a) * r * 0.78);
    if (i == 0) {
      burst.moveTo(pt.dx, pt.dy);
    } else {
      burst.lineTo(pt.dx, pt.dy);
    }
  }
  burst.close();
  canvas.drawPath(burst, Paint()..color = Color(t.accent));
  canvas.drawPath(
    burst,
    Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8,
  );
  // Bold meme panels, slight wobble.
  final panels = <(Offset, double, double, int)>[
    (const Offset(-118, -88), 330, 210, t.primary),
    (const Offset(128, 66), 300, 190, t.secondary),
    (const Offset(-150, 118), 210, 130, t.bg),
  ];
  for (var i = 0; i < panels.length; i++) {
    final (off, pw, ph, col) = panels[i];
    canvas.save();
    canvas.translate(c.dx + off.dx, c.dy + off.dy);
    canvas.rotate((i - 1) * 0.07 + sin(time * 2.4 + i * 2.1) * 0.02);
    final rect = Rect.fromCenter(center: Offset.zero, width: pw, height: ph);
    canvas.drawRect(rect.translate(12, 12), Paint()..color = ink);
    canvas.drawRect(rect, Paint()..color = Color(col));
    canvas.drawRect(
      rect,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 9,
    );
    // Halftone dots in one corner.
    for (var gx = 0; gx < 5; gx++) {
      for (var gy = 0; gy < 3; gy++) {
        canvas.drawCircle(
          Offset(-pw / 2 + 26 + gx * 24, -ph / 2 + 24 + gy * 24),
          6,
          Paint()..color = ink.withValues(alpha: 0.45),
        );
      }
    }
    canvas.restore();
  }
  _drawGlyph(canvas, '!', c + const Offset(128, 66), 130, ink);
  _drawGlyph(canvas, '?', c + const Offset(-118, -88), 110, Color(t.bg));
  // Speed lines.
  final speed = Paint()
    ..color = ink
    ..strokeWidth = 9
    ..strokeCap = StrokeCap.round;
  for (var i = 0; i < 3; i++) {
    final y = c.dy - 190 + i * 44.0;
    canvas.drawLine(Offset(c.dx - 320, y), Offset(c.dx - 238, y), speed);
    canvas.drawLine(
      Offset(c.dx + 238, y + 150),
      Offset(c.dx + 320, y + 150),
      speed,
    );
  }
}

void _motifRetroTv(Canvas canvas, AnimationTemplate t, Offset c, double time) {
  final ink = Color(t.ink);
  // Antennae.
  final ant = Paint()
    ..color = ink
    ..strokeWidth = 8
    ..strokeCap = StrokeCap.round;
  final wob = sin(time * 3) * 8;
  canvas.drawLine(c + const Offset(0, -196), c + Offset(-150 + wob, -330), ant);
  canvas.drawLine(c + const Offset(0, -196), c + Offset(160 - wob, -322), ant);
  canvas.drawCircle(
    c + Offset(-150 + wob, -330),
    15,
    Paint()..color = Color(t.accent),
  );
  canvas.drawCircle(
    c + Offset(160 - wob, -322),
    15,
    Paint()..color = Color(t.primary),
  );
  // Body.
  final body = Rect.fromCenter(center: c, width: 570, height: 420);
  canvas.drawRRect(
    RRect.fromRectAndRadius(body, const Radius.circular(42)),
    Paint()..color = Color(t.primary),
  );
  canvas.drawRRect(
    RRect.fromRectAndRadius(body, const Radius.circular(42)),
    Paint()
      ..color = ink.withValues(alpha: 0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6,
  );
  // Screen with static (reseeded ~10x/sec so it flickers).
  final screen = Rect.fromLTWH(body.left + 36, body.top + 36, 400, 348);
  canvas.save();
  canvas.clipRRect(RRect.fromRectAndRadius(screen, const Radius.circular(30)));
  canvas.drawRect(screen, Paint()..color = const Color(0xFF101418));
  final noise = Random((time * 10).floor() * 31 + 7);
  for (var i = 0; i < 260; i++) {
    final g = 90 + noise.nextInt(165);
    canvas.drawRect(
      Rect.fromLTWH(
        screen.left + noise.nextDouble() * screen.width,
        screen.top + noise.nextDouble() * screen.height,
        7,
        5,
      ),
      Paint()..color = Color.fromARGB(255, g, g, g),
    );
  }
  // Colour-bar strip along the screen bottom.
  const bars = [
    0xFFFACC15,
    0xFF22D3EE,
    0xFF4ADE80,
    0xFFF472B6,
    0xFFEF4444,
    0xFF3B82F6,
  ];
  for (var i = 0; i < bars.length; i++) {
    canvas.drawRect(
      Rect.fromLTWH(
        screen.left + i * screen.width / bars.length,
        screen.bottom - 52,
        screen.width / bars.length,
        52,
      ),
      Paint()..color = Color(bars[i]).withValues(alpha: 0.85),
    );
  }
  // Rolling bright band + scanlines.
  final rollY = screen.top + ((time * 130) % (screen.height + 80)) - 40;
  canvas.drawRect(
    Rect.fromLTWH(screen.left, rollY, screen.width, 34),
    Paint()..color = Colors.white.withValues(alpha: 0.14),
  );
  final scan = Paint()..color = Colors.black.withValues(alpha: 0.22);
  for (var y = screen.top; y < screen.bottom; y += 8) {
    canvas.drawRect(Rect.fromLTWH(screen.left, y, screen.width, 3), scan);
  }
  canvas.restore();
  canvas.drawRRect(
    RRect.fromRectAndRadius(screen, const Radius.circular(30)),
    Paint()
      ..color = ink.withValues(alpha: 0.6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6,
  );
  // Knobs + speaker slits.
  for (var i = 0; i < 2; i++) {
    final knob = Offset(body.right - 66, body.top + 92 + i * 104);
    canvas.drawCircle(knob, 34, Paint()..color = Color(t.secondary));
    canvas.drawLine(
      knob,
      knob +
          Offset(
            cos(time * (i == 0 ? 0.7 : -0.4)) * 26,
            sin(time * (i == 0 ? 0.7 : -0.4)) * 26,
          ),
      Paint()
        ..color = ink
        ..strokeWidth = 8
        ..strokeCap = StrokeCap.round,
    );
  }
  for (var i = 0; i < 4; i++) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(body.right - 104, body.bottom - 118 + i * 24, 76, 10),
        const Radius.circular(5),
      ),
      Paint()..color = ink.withValues(alpha: 0.55),
    );
  }
  // Feet.
  canvas.drawLine(
    c + const Offset(-190, 210),
    c + const Offset(-228, 262),
    ant,
  );
  canvas.drawLine(c + const Offset(190, 210), c + const Offset(228, 262), ant);
}

void _motifPaperStop(
  Canvas canvas,
  AnimationTemplate t,
  Offset c,
  double time,
) {
  // Stop-motion jitter: position steps ~6x/sec, never smooth.
  final step = (time * 6).floor();
  final jx = sin(step * 12.9898) * 5;
  final jy = cos(step * 7.233) * 4;
  final jr = sin(step * 3.7) * 0.018;
  final cols = [t.secondary, t.accent, t.bg];
  for (var i = 0; i < 3; i++) {
    canvas.save();
    canvas.translate(
      c.dx + (i - 1) * 26 + jx * (i + 1) / 2,
      c.dy - 30 + i * 30 + jy * (i + 1) / 2,
    );
    canvas.rotate((i - 1) * 0.09 + jr * (i + 1));
    final pw = 500.0 - i * 56;
    final ph = 350.0 - i * 34;
    // Torn-edge paper sheet.
    final sheet = Path()
      ..moveTo(-pw / 2, -ph / 2 + 12)
      ..lineTo(-pw / 6, -ph / 2 - 6)
      ..lineTo(pw / 3, -ph / 2 + 8)
      ..lineTo(pw / 2, -ph / 2 + 20)
      ..lineTo(pw / 2 - 14, ph / 6)
      ..lineTo(pw / 2, ph / 2 - 10)
      ..lineTo(pw / 5, ph / 2 + 6)
      ..lineTo(-pw / 3, ph / 2 - 8)
      ..lineTo(-pw / 2 + 10, ph / 4)
      ..close();
    canvas.drawPath(
      sheet.shift(const Offset(10, 12)),
      Paint()..color = Colors.black.withValues(alpha: 0.16),
    );
    canvas.drawPath(sheet, Paint()..color = Color(cols[i]));
    if (i == 2) {
      // Doodle on the top sheet: sun + house lines.
      final pen = Paint()
        ..color = Color(t.primary)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..strokeCap = StrokeCap.round;
      canvas.drawCircle(const Offset(-128, -92), 36, pen);
      for (var k = 0; k < 8; k++) {
        final a = k * pi / 4;
        canvas.drawLine(
          Offset(-128 + cos(a) * 48, -92 + sin(a) * 48),
          Offset(-128 + cos(a) * 66, -92 + sin(a) * 66),
          pen,
        );
      }
      final house = Path()
        ..moveTo(10, 96)
        ..lineTo(10, -6)
        ..lineTo(96, -78)
        ..lineTo(182, -6)
        ..lineTo(182, 96)
        ..close();
      canvas.drawPath(house, pen);
      canvas.drawRect(const Rect.fromLTWH(74, 28, 44, 68), pen);
      canvas.drawLine(const Offset(-190, 96), const Offset(200, 96), pen);
    }
    // Tape strip on the top edge.
    canvas.save();
    canvas.translate((i - 1) * 90.0, -ph / 2);
    canvas.rotate((i - 1) * 0.16);
    canvas.drawRect(
      Rect.fromCenter(center: Offset.zero, width: 130, height: 40),
      Paint()..color = const Color(0xFFF5E6B8).withValues(alpha: 0.82),
    );
    canvas.restore();
    canvas.restore();
  }
}

void _motifStickNight(
  Canvas canvas,
  AnimationTemplate t,
  Offset c,
  double time,
) {
  // Twinkling stars (fixed positions, pulsing alpha).
  final rng = Random(99);
  for (var i = 0; i < 70; i++) {
    final x = rng.nextDouble() * animationWidth;
    final y = rng.nextDouble() * 760;
    final tw = 0.35 + 0.65 * (0.5 + 0.5 * sin(time * 3 + i * 1.7));
    canvas.drawCircle(
      Offset(x, y),
      1.8 + rng.nextDouble() * 2.6,
      Paint()..color = Colors.white.withValues(alpha: tw),
    );
  }
  // Crescent moon with glow, upper right of hero.
  final moon = c + const Offset(168, -150);
  canvas.drawCircle(
    moon,
    118,
    Paint()..color = const Color(0xFFFDE68A).withValues(alpha: 0.16),
  );
  canvas.drawCircle(moon, 84, Paint()..color = const Color(0xFFFDE68A));
  canvas.drawCircle(
    moon + const Offset(38, -22),
    72,
    Paint()..color = Color(t.bg),
  );
  // Shooting star every few seconds.
  final shoot = (time % 4.0) / 4.0;
  if (shoot < 0.22) {
    final k = shoot / 0.22;
    final head = Offset(90 + k * 420, 130 + k * 190);
    canvas.drawLine(
      head,
      head + const Offset(-86, -40),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.85 * (1 - k))
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(head, 6, Paint()..color = Colors.white);
  }
  // Distant neon rooftops silhouette.
  final roof = Path()..moveTo(-40, c.dy + 268);
  final heights = [70.0, 128.0, 92.0, 156.0, 104.0, 140.0, 80.0];
  var x = -40.0;
  for (final hh in heights) {
    roof.lineTo(x, c.dy + 268 - hh);
    roof.lineTo(x + 108, c.dy + 268 - hh);
    roof.lineTo(x + 108, c.dy + 268);
    x += 108;
  }
  roof.lineTo(animationWidth + 40, c.dy + 268);
  roof.close();
  canvas.drawPath(roof, Paint()..color = const Color(0xFF0B1233));
  canvas.drawPath(
    roof,
    Paint()
      ..color = Color(t.accent).withValues(alpha: 0.65)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3,
  );
  // Lit windows.
  final winRng = Random(7);
  for (var i = 0; i < 26; i++) {
    canvas.drawRect(
      Rect.fromLTWH(
        winRng.nextDouble() * animationWidth,
        c.dy + 140 + winRng.nextDouble() * 110,
        11,
        14,
      ),
      Paint()..color = const Color(0xFFFDE68A).withValues(alpha: 0.85),
    );
  }
}

// ---------------------------------------------------------------- character

/// Whole-body motion per action: jump / lean / shake / sway.
({double dx, double dy, double rot, double squash}) _actionMotion(
  AnimationAction a,
  double time,
) {
  switch (a) {
    case AnimationAction.celebrate:
      return (
        dx: 0,
        dy: -sin(time * 7).abs() * 46,
        rot: sin(time * 7) * 0.05,
        squash: 1,
      );
    case AnimationAction.success:
      return (dx: 0, dy: -sin(time * 6).abs() * 40, rot: 0, squash: 1);
    case AnimationAction.money:
      return (
        dx: 0,
        dy: -sin(time * 8).abs() * 26,
        rot: sin(time * 8) * 0.04,
        squash: 1,
      );
    case AnimationAction.scared:
      return (dx: sin(time * 42) * 4.5, dy: 4, rot: -0.13, squash: 0.96);
    case AnimationAction.think:
      return (
        dx: 0,
        dy: sin(time * 2) * 3,
        rot: 0.06 + sin(time * 1.6) * 0.02,
        squash: 1,
      );
    case AnimationAction.question:
      return (
        dx: 0,
        dy: -sin(time * 5).abs() * 10,
        rot: sin(time * 2.5) * 0.06,
        squash: 1,
      );
    case AnimationAction.sleep:
      return (
        dx: sin(time * 1.4) * 7,
        dy: 12 + sin(time * 1.4) * 4,
        rot: 0.10 + sin(time * 1.4) * 0.045,
        squash: 0.94,
      );
    case AnimationAction.run:
      return (
        dx: sin(time * 3.2) * 26,
        dy: -sin(time * 13).abs() * 16,
        rot: 0.17,
        squash: 1,
      );
    case AnimationAction.love:
      return (
        dx: sin(time * 2.2) * 6,
        dy: -8 + sin(time * 2.2) * 7,
        rot: sin(time * 2.2) * 0.04,
        squash: 1,
      );
    case AnimationAction.sad:
      return (dx: 0, dy: 14 + sin(time * 2) * 2, rot: 0.07, squash: 0.93);
    case AnimationAction.angry:
      return (dx: sin(time * 36) * 3.5, dy: 2, rot: 0.09, squash: 0.97);
    case AnimationAction.surprise:
      return (
        dx: -6,
        dy: -sin(time * 4.6).abs() * 52,
        rot: -0.10,
        squash: 1.03,
      );
    case AnimationAction.point:
      return (dx: 6, dy: -sin(time * 4).abs() * 7, rot: 0.07, squash: 1);
    case AnimationAction.dance:
      return (
        dx: sin(time * 5.2) * 30,
        dy: -sin(time * 10.4).abs() * 20,
        rot: sin(time * 5.2) * 0.13,
        squash: 1,
      );
    case AnimationAction.wave:
      return (
        dx: 0,
        dy: -sin(time * 5).abs() * 9,
        rot: sin(time * 2.5) * 0.03,
        squash: 1,
      );
  }
}

void _paintCharacter(
  Canvas canvas,
  AnimationTemplate t,
  Offset feet,
  double scale,
  double time,
  AnimationDirection direction,
) {
  final a = direction.action;
  final swing = sin(time * (a == AnimationAction.run ? 13 : 6)) * 0.5;
  final m = _actionMotion(a, time);
  canvas.save();
  canvas.translate(feet.dx, feet.dy);
  // Shadow stays on the ground, shrinks as the character jumps.
  final shadowW = (110 + m.dy * 0.7).clamp(52.0, 118.0);
  canvas.drawOval(
    Rect.fromCenter(center: const Offset(0, 6), width: shadowW, height: 26),
    Paint()..color = Colors.black.withValues(alpha: 0.18),
  );
  canvas.translate(m.dx, m.dy);
  canvas.rotate(m.rot);
  canvas.scale(scale, scale * m.squash);

  switch (t.character) {
    case 'stick':
      _paintStick(canvas, t, time, direction, swing);
    case 'blocky':
      _paintBlocky(canvas, t, time, direction, swing);
    case 'capsule':
      _paintCapsule(canvas, t, time, direction, swing);
    default: // round
      _paintRound(canvas, t, time, direction, swing);
  }

  _paintProp(canvas, t, direction, time);
  canvas.restore();
}

/// Stick figure with a clearly different arm/leg pose per action.
void _paintStick(
  Canvas canvas,
  AnimationTemplate t,
  double time,
  AnimationDirection d,
  double swing,
) {
  final ink = Color(t.ink);
  final pen = Paint()
    ..color = ink
    ..strokeWidth = 13
    ..strokeCap = StrokeCap.round;
  final a = d.action;
  final pump = sin(time * 13);
  final alt = sin(time * 8);
  // Defaults: walking.
  var handL = Offset(-54, -72 + swing * 26);
  var handR = Offset(54, -72 - swing * 26);
  var elbowL = Offset(-66, -98);
  var elbowR = Offset(66, -98);
  var footL = Offset(-40 + swing * 30, 0);
  var footR = Offset(40 - swing * 30, 0);
  var droop = 0.0; // head/shoulder drop (sad, sleep)
  var leanX = 0.0; // head/shoulder sideways shift
  switch (a) {
    case AnimationAction.celebrate:
      handL = Offset(-68, -198 + alt * 10);
      handR = Offset(68, -198 - alt * 10);
      elbowL = const Offset(-58, -152);
      elbowR = const Offset(58, -152);
      footL = const Offset(-48, -20);
      footR = const Offset(48, -20);
    case AnimationAction.money:
      handL = Offset(-72, -182 + alt * 34); // tossing coins up
      handR = Offset(72, -182 - alt * 34);
      elbowL = const Offset(-62, -140);
      elbowR = const Offset(62, -140);
      footL = const Offset(-44, -8);
      footR = const Offset(44, -8);
    case AnimationAction.scared:
      handL = const Offset(-64, -156); // palms out, recoiling
      handR = const Offset(64, -156);
      elbowL = const Offset(-56, -116);
      elbowR = const Offset(56, -116);
      footL = const Offset(-36, 0);
      footR = const Offset(18, 0);
      leanX = -16;
    case AnimationAction.think:
      handR = const Offset(16, -138); // hand on chin
      elbowR = const Offset(60, -94);
      handL = const Offset(-42, -74); // hand on hip
      elbowL = const Offset(-68, -102);
      footL = const Offset(-30, 0);
      footR = const Offset(34, 0);
      droop = 7;
      leanX = 7;
    case AnimationAction.question:
      handL = const Offset(-76, -122); // shrug, palms up
      handR = const Offset(76, -122);
      elbowL = const Offset(-58, -92);
      elbowR = const Offset(58, -92);
      footL = const Offset(-42, 0);
      footR = const Offset(42, 0);
      droop = -4;
    case AnimationAction.success:
      handL = const Offset(-30, -210); // holding trophy overhead
      handR = const Offset(30, -210);
      elbowL = const Offset(-46, -164);
      elbowR = const Offset(46, -164);
      footL = const Offset(-46, -16);
      footR = const Offset(46, -16);
    case AnimationAction.sleep:
      handL = const Offset(-42, -56);
      handR = const Offset(42, -56);
      elbowL = const Offset(-52, -88);
      elbowR = const Offset(52, -88);
      footL = const Offset(-54, -4); // legs stretched forward
      footR = const Offset(54, -4);
      droop = 28;
      leanX = 12;
    case AnimationAction.run:
      handL = Offset(-58, -96 + pump * 34);
      handR = Offset(58, -96 - pump * 34);
      elbowL = Offset(-64, -118 + pump * 16);
      elbowR = Offset(64, -118 - pump * 16);
      footL = Offset(-66 + pump * 26, -30 + pump * 26);
      footR = Offset(66 - pump * 26, -30 - pump * 26);
      leanX = 14;
    case AnimationAction.love:
      handL = const Offset(-15, -104); // hands to heart
      handR = const Offset(15, -104);
      elbowL = const Offset(-56, -92);
      elbowR = const Offset(56, -92);
      footL = const Offset(-24, 0);
      footR = const Offset(24, 0);
    case AnimationAction.sad:
      handL = const Offset(-37, -50); // limp arms
      handR = const Offset(37, -50);
      elbowL = const Offset(-46, -84);
      elbowR = const Offset(46, -84);
      footL = Offset(-32 + swing * 12, 0);
      footR = Offset(32 - swing * 12, 0);
      droop = 30;
      leanX = 5;
    case AnimationAction.angry:
      handL = Offset(-60, -90 + sin(time * 36) * 3); // clenched fists
      handR = Offset(60, -90 - sin(time * 36) * 3);
      elbowL = const Offset(-68, -122);
      elbowR = const Offset(68, -122);
      footL = const Offset(-50, 0); // wide stance
      footR = const Offset(50, 0);
      leanX = 9;
      droop = 6;
    case AnimationAction.surprise:
      handL = const Offset(-76, -180);
      handR = const Offset(76, -180);
      elbowL = const Offset(-66, -138);
      elbowR = const Offset(66, -138);
      footL = const Offset(-50, -14);
      footR = const Offset(50, -14);
      leanX = -11;
    case AnimationAction.point:
      handR = const Offset(100, -134); // straight pointing arm
      elbowR = const Offset(52, -126);
      handL = const Offset(-52, -76);
      elbowL = const Offset(-64, -100);
      footL = const Offset(-44, 0);
      footR = const Offset(40, 0);
      leanX = 8;
    case AnimationAction.dance:
      handL = Offset(-70, -150 + alt * 62);
      handR = Offset(70, -150 - alt * 62);
      elbowL = Offset(-66, -116 + alt * 24);
      elbowR = Offset(66, -116 - alt * 24);
      footL = Offset(-38 + alt * 30, alt > 0 ? -18 : 0);
      footR = Offset(38 + alt * 30, alt > 0 ? 0 : -18);
    case AnimationAction.wave:
      handR = Offset(66 + sin(time * 9) * 20, -196); // waving hand
      elbowR = const Offset(56, -150);
  }
  final hip = Offset(leanX * 0.4, -58 + droop * 0.45);
  final shoulder = Offset(leanX, -116 + droop);
  final headC = Offset(leanX * 1.35, -168 + droop);
  // Legs (knee bent forward).
  for (final foot in [footL, footR]) {
    final knee = Offset((hip.dx + foot.dx) / 2 + 13, (hip.dy + foot.dy) / 2);
    canvas.drawLine(hip, knee, pen);
    canvas.drawLine(knee, foot, pen);
  }
  // Torso + arms.
  canvas.drawLine(shoulder, hip, pen);
  canvas.drawLine(shoulder, elbowL, pen);
  canvas.drawLine(elbowL, handL, pen);
  canvas.drawLine(shoulder, elbowR, pen);
  canvas.drawLine(elbowR, handR, pen);
  if (a == AnimationAction.angry) {
    canvas.drawCircle(handL, 13, Paint()..color = ink);
    canvas.drawCircle(handR, 13, Paint()..color = ink);
  }
  // Head + expression face.
  canvas.drawCircle(headC, 34, pen..style = PaintingStyle.stroke);
  _paintFace(canvas, headC, 34, d.expression, ink);
}

void _paintBlocky(
  Canvas canvas,
  AnimationTemplate t,
  double time,
  AnimationDirection d,
  double swing,
) {
  final primary = Color(t.primary);
  final secondary = Color(t.secondary);
  final accent = Color(t.accent);
  final ink = Color(t.ink);
  final a = d.action;
  void box(Rect r, Color c) {
    canvas.drawRect(r, Paint()..color = c);
    canvas.drawRect(
      r,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.16)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  final droop = switch (a) {
    AnimationAction.sad || AnimationAction.sleep => 20.0,
    AnimationAction.think || AnimationAction.angry => 7.0,
    _ => 0.0,
  };
  // Legs.
  final legSwing = a == AnimationAction.run ? swing * 44 : swing * 12;
  final jump =
      a == AnimationAction.celebrate ||
      a == AnimationAction.success ||
      a == AnimationAction.surprise;
  box(
    Rect.fromLTWH(jump ? -46 : -34 + legSwing, -62, 30, jump ? 46 : 62),
    secondary,
  );
  box(
    Rect.fromLTWH(jump ? 16 : 4 - legSwing, -62, 30, jump ? 46 : 62),
    _shade(secondary, 0.85),
  );
  // Torso.
  box(Rect.fromLTWH(-40, -142 + droop * 0.4, 80, 82), primary);
  // Arms per action.
  final alt = sin(time * 8) * 34;
  final (armL, armR) = switch (a) {
    AnimationAction.celebrate ||
    AnimationAction.success ||
    AnimationAction.money ||
    AnimationAction.surprise => (
      const Rect.fromLTWH(-72, -216, 26, 76),
      const Rect.fromLTWH(46, -216, 26, 76),
    ),
    AnimationAction.scared => (
      const Rect.fromLTWH(-76, -196, 26, 64),
      const Rect.fromLTWH(50, -196, 26, 64),
    ),
    AnimationAction.wave => (
      Rect.fromLTWH(-68, -140 + swing * 14, 26, 74),
      Rect.fromLTWH(46 + sin(time * 9) * 12, -222, 26, 82),
    ),
    AnimationAction.point => (
      const Rect.fromLTWH(-68, -140, 26, 74),
      const Rect.fromLTWH(42, -146, 80, 26),
    ),
    AnimationAction.question => (
      const Rect.fromLTWH(-82, -144, 42, 24),
      const Rect.fromLTWH(40, -144, 42, 24),
    ),
    AnimationAction.love => (
      const Rect.fromLTWH(-46, -118, 42, 24),
      const Rect.fromLTWH(4, -118, 42, 24),
    ),
    AnimationAction.think => (
      const Rect.fromLTWH(-72, -106, 34, 24),
      const Rect.fromLTWH(42, -138, 26, 46),
    ),
    AnimationAction.angry => (
      const Rect.fromLTWH(-74, -120, 26, 50),
      const Rect.fromLTWH(48, -120, 26, 50),
    ),
    AnimationAction.dance => (
      Rect.fromLTWH(-72, -176 + alt, 26, 76),
      Rect.fromLTWH(46, -176 - alt, 26, 76),
    ),
    AnimationAction.run => (
      Rect.fromLTWH(-68, -140 + swing * 40, 26, 74),
      Rect.fromLTWH(42, -140 - swing * 40, 26, 74),
    ),
    _ => (
      Rect.fromLTWH(-68, -140 + droop + swing * 10, 26, 74),
      Rect.fromLTWH(42, -140 + droop - swing * 10, 26, 74),
    ),
  };
  box(armL, _shade(primary, 0.85));
  box(armR, _shade(primary, 0.85));
  if (a == AnimationAction.think) {
    box(Rect.fromLTWH(14, -166 + droop, 32, 24), _shade(primary, 0.85));
  }
  // Square head + expression.
  box(Rect.fromLTWH(-38, -218 + droop, 76, 76), accent);
  _paintFace(canvas, Offset(0, -180 + droop), 36, d.expression, ink);
}

void _paintCapsule(
  Canvas canvas,
  AnimationTemplate t,
  double time,
  AnimationDirection d,
  double swing,
) {
  final primary = Color(t.primary);
  final accent = Color(t.accent);
  final ink = Color(t.ink);
  final a = d.action;
  final droop = switch (a) {
    AnimationAction.sad || AnimationAction.sleep => 18.0,
    AnimationAction.think || AnimationAction.angry => 6.0,
    _ => 0.0,
  };
  // Arms first (behind body edge), hands per action.
  final alt = sin(time * 8);
  final pump = sin(time * 13);
  final (handL, handR) = switch (a) {
    AnimationAction.celebrate || AnimationAction.success => (
      Offset(-74, -204 + alt * 10),
      Offset(74, -204 - alt * 10),
    ),
    AnimationAction.money => (
      Offset(-78, -188 + alt * 32),
      Offset(78, -188 - alt * 32),
    ),
    AnimationAction.scared || AnimationAction.surprise => (
      const Offset(-78, -178),
      const Offset(78, -178),
    ),
    AnimationAction.think => (const Offset(-62, -76), const Offset(20, -140)),
    AnimationAction.question => (
      const Offset(-88, -126),
      const Offset(88, -126),
    ),
    AnimationAction.love => (const Offset(-14, -106), const Offset(14, -106)),
    AnimationAction.angry => (const Offset(-72, -92), const Offset(72, -92)),
    AnimationAction.point => (const Offset(-80, -78), const Offset(108, -138)),
    AnimationAction.dance => (
      Offset(-80, -156 + alt * 60),
      Offset(80, -156 - alt * 60),
    ),
    AnimationAction.run => (
      Offset(-74, -100 + pump * 36),
      Offset(74, -100 - pump * 36),
    ),
    AnimationAction.wave => (
      Offset(-84, -72 + swing * 18),
      Offset(74 + sin(time * 9) * 20, -206),
    ),
    _ => (
      Offset(-76, -64 + droop + swing * 12),
      Offset(76, -64 + droop - swing * 12),
    ),
  };
  final armPen = Paint()
    ..color = primary
    ..strokeWidth = 20
    ..strokeCap = StrokeCap.round;
  canvas.drawLine(Offset(-40, -118 + droop * 0.5), handL, armPen);
  canvas.drawLine(Offset(40, -118 + droop * 0.5), handR, armPen);
  // Rounded body + head.
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromLTWH(-44, -150 + droop * 0.4, 88, 150 - droop * 0.4),
      const Radius.circular(44),
    ),
    Paint()..color = primary,
  );
  final headC = Offset(0, -168 + droop);
  canvas.drawCircle(headC, 42, Paint()..color = accent);
  _paintFace(canvas, headC, 42, d.expression, ink);
}

void _paintRound(
  Canvas canvas,
  AnimationTemplate t,
  double time,
  AnimationDirection d,
  double swing,
) {
  final primary = Color(t.primary);
  final secondary = Color(t.secondary);
  final accent = Color(t.accent);
  final ink = Color(t.ink);
  final a = d.action;
  canvas.drawCircle(const Offset(0, -92), 78, Paint()..color = primary);
  canvas.drawOval(
    Rect.fromCenter(center: const Offset(0, -58), width: 92, height: 78),
    Paint()..color = Colors.white.withValues(alpha: 0.88),
  );
  // Beak / nose.
  final beak = Path()
    ..moveTo(16, -128)
    ..lineTo(64, -112)
    ..lineTo(16, -96)
    ..close();
  canvas.drawPath(beak, Paint()..color = accent);
  // Eye per expression.
  const eyeC = Offset(-6, -134);
  switch (d.expression) {
    case AnimationExpression.love:
      _drawHeart(canvas, eyeC, 30, const Color(0xFFE11D48));
    case AnimationExpression.sleepy || AnimationExpression.sad:
      canvas.drawArc(
        Rect.fromCenter(center: eyeC, width: 34, height: 24),
        0.15 * pi,
        0.7 * pi,
        false,
        Paint()
          ..color = ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..strokeCap = StrokeCap.round,
      );
    case AnimationExpression.happy:
      canvas.drawArc(
        Rect.fromCenter(center: eyeC, width: 34, height: 26),
        1.1 * pi,
        0.8 * pi,
        false,
        Paint()
          ..color = ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..strokeCap = StrokeCap.round,
      );
    default:
      final wide =
          d.expression == AnimationExpression.scared ||
          d.expression == AnimationExpression.surprised;
      canvas.drawCircle(eyeC, wide ? 21 : 17, Paint()..color = Colors.white);
      canvas.drawCircle(
        eyeC + Offset(d.expression == AnimationExpression.think ? 5 : 4, 0),
        wide ? 6 : 8,
        Paint()..color = ink,
      );
      if (d.expression == AnimationExpression.angry ||
          d.expression == AnimationExpression.think) {
        canvas.drawLine(
          eyeC + const Offset(-18, -24),
          eyeC + const Offset(16, -12),
          Paint()
            ..color = ink
            ..strokeWidth = 7
            ..strokeCap = StrokeCap.round,
        );
      }
  }
  // Small mouth under the beak.
  final mouth = Paint()
    ..color = ink
    ..style = PaintingStyle.stroke
    ..strokeWidth = 5
    ..strokeCap = StrokeCap.round;
  switch (d.expression) {
    case AnimationExpression.surprised || AnimationExpression.scared:
      canvas.drawCircle(const Offset(26, -80), 9, mouth);
    case AnimationExpression.sad || AnimationExpression.angry:
      canvas.drawArc(
        Rect.fromCenter(center: const Offset(24, -66), width: 34, height: 24),
        1.15 * pi,
        0.7 * pi,
        false,
        mouth,
      );
    case AnimationExpression.sleepy:
      canvas.drawLine(const Offset(14, -78), const Offset(36, -78), mouth);
    default:
      canvas.drawArc(
        Rect.fromCenter(center: const Offset(24, -86), width: 34, height: 24),
        0.2 * pi,
        0.6 * pi,
        false,
        mouth,
      );
  }
  // Wing: raised for celebrate/point/wave, drooped sad/sleep,
  // fast flap for run/dance.
  final wingRot = switch (a) {
    AnimationAction.celebrate ||
    AnimationAction.success ||
    AnimationAction.money ||
    AnimationAction.surprise ||
    AnimationAction.scared => -2.2 + sin(time * 9) * 0.3,
    AnimationAction.wave => -2.4 + sin(time * 9) * 0.45,
    AnimationAction.point => -1.5,
    AnimationAction.sad || AnimationAction.sleep => 0.55,
    AnimationAction.love || AnimationAction.think => -0.15,
    AnimationAction.angry => 0.25 + sin(time * 30) * 0.06,
    AnimationAction.run ||
    AnimationAction.dance => -0.6 + sin(time * 13) * 0.55,
    _ => -0.5 + sin(time * 8) * 0.35,
  };
  canvas.save();
  canvas.translate(-52, -92);
  canvas.rotate(wingRot);
  canvas.drawOval(
    Rect.fromCenter(center: const Offset(-34, 0), width: 84, height: 40),
    Paint()..color = secondary,
  );
  canvas.restore();
  final foot = Paint()
    ..color = accent
    ..strokeWidth = 9
    ..strokeCap = StrokeCap.round;
  final step = a == AnimationAction.run ? swing * 30 : swing * 16;
  canvas.drawLine(Offset(-24 + step, -16), Offset(-24 + step, 2), foot);
  canvas.drawLine(Offset(24 - step, -16), Offset(24 - step, 2), foot);
}

/// Two-eye face (stick / capsule / blocky) per expression.
/// [r] is the head radius; features scale with it.
void _paintFace(
  Canvas canvas,
  Offset c,
  double r,
  AnimationExpression e,
  Color ink,
) {
  final eyeDx = r * 0.38;
  final eyeY = c.dy - r * 0.14;
  final pen = Paint()
    ..color = ink
    ..style = PaintingStyle.stroke
    ..strokeWidth = r * 0.13
    ..strokeCap = StrokeCap.round;
  final fill = Paint()..color = ink;
  void brow(double side, double tilt, double lift) {
    canvas.drawLine(
      Offset(c.dx + side * eyeDx - r * 0.24, eyeY - r * 0.42 + lift - tilt),
      Offset(c.dx + side * eyeDx + r * 0.24, eyeY - r * 0.42 + lift + tilt),
      pen,
    );
  }

  switch (e) {
    case AnimationExpression.happy:
      for (final side in [-1.0, 1.0]) {
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(c.dx + side * eyeDx, eyeY + r * 0.08),
            width: r * 0.52,
            height: r * 0.44,
          ),
          1.08 * pi,
          0.84 * pi,
          false,
          pen,
        );
      }
    case AnimationExpression.love:
      for (final side in [-1.0, 1.0]) {
        _drawHeart(
          canvas,
          Offset(c.dx + side * eyeDx, eyeY),
          r * 0.52,
          const Color(0xFFE11D48),
        );
      }
    case AnimationExpression.sleepy:
      for (final side in [-1.0, 1.0]) {
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(c.dx + side * eyeDx, eyeY - r * 0.1),
            width: r * 0.52,
            height: r * 0.4,
          ),
          0.12 * pi,
          0.76 * pi,
          false,
          pen,
        );
      }
    case AnimationExpression.scared || AnimationExpression.surprised:
      for (final side in [-1.0, 1.0]) {
        final ec = Offset(c.dx + side * eyeDx, eyeY);
        canvas.drawCircle(ec, r * 0.27, Paint()..color = Colors.white);
        canvas.drawCircle(ec, r * 0.27, pen..strokeWidth = r * 0.08);
        canvas.drawCircle(ec, r * 0.1, fill);
        brow(side, -side * r * 0.1, -r * 0.14);
      }
      pen.strokeWidth = r * 0.13;
    case AnimationExpression.angry:
      for (final side in [-1.0, 1.0]) {
        canvas.drawCircle(
          Offset(c.dx + side * eyeDx, eyeY + r * 0.06),
          r * 0.11,
          fill,
        );
        brow(side, side * r * 0.2, r * 0.06); // angled down to centre
      }
    case AnimationExpression.sad:
      for (final side in [-1.0, 1.0]) {
        canvas.drawCircle(
          Offset(c.dx + side * eyeDx, eyeY + r * 0.08),
          r * 0.11,
          fill,
        );
        brow(side, -side * r * 0.18, r * 0.02); // inner ends up
      }
    case AnimationExpression.think:
      // One squinting eye, one open, gaze to the side.
      canvas.drawLine(
        Offset(c.dx - eyeDx - r * 0.22, eyeY),
        Offset(c.dx - eyeDx + r * 0.22, eyeY),
        pen,
      );
      canvas.drawCircle(Offset(c.dx + eyeDx + r * 0.08, eyeY), r * 0.12, fill);
      brow(-1, 0, r * 0.1);
      brow(1, -r * 0.12, -r * 0.08);
    case AnimationExpression.neutral:
      for (final side in [-1.0, 1.0]) {
        canvas.drawCircle(Offset(c.dx + side * eyeDx, eyeY), r * 0.12, fill);
      }
  }
  // Mouth.
  final mouthC = Offset(c.dx, c.dy + r * 0.34);
  switch (e) {
    case AnimationExpression.happy || AnimationExpression.love:
      canvas.drawArc(
        Rect.fromCenter(
          center: mouthC - Offset(0, r * 0.16),
          width: r * 0.95,
          height: r * 0.8,
        ),
        0.18 * pi,
        0.64 * pi,
        false,
        pen,
      );
    case AnimationExpression.scared || AnimationExpression.surprised:
      canvas.drawCircle(mouthC, r * 0.2, pen);
    case AnimationExpression.sad:
      canvas.drawArc(
        Rect.fromCenter(
          center: mouthC + Offset(0, r * 0.42),
          width: r * 0.8,
          height: r * 0.65,
        ),
        1.18 * pi,
        0.64 * pi,
        false,
        pen,
      );
    case AnimationExpression.angry:
      // Gritted teeth zigzag.
      final path = Path()..moveTo(c.dx - r * 0.36, mouthC.dy);
      for (var i = 1; i <= 4; i++) {
        path.lineTo(
          c.dx - r * 0.36 + i * r * 0.18,
          mouthC.dy + (i.isOdd ? r * 0.14 : 0),
        );
      }
      canvas.drawPath(path, pen);
    case AnimationExpression.sleepy:
      canvas.drawCircle(mouthC, r * 0.13, pen);
    case AnimationExpression.think:
      canvas.drawLine(
        Offset(c.dx - r * 0.1, mouthC.dy + r * 0.06),
        Offset(c.dx + r * 0.34, mouthC.dy - r * 0.06),
        pen,
      );
    case AnimationExpression.neutral:
      canvas.drawArc(
        Rect.fromCenter(
          center: mouthC - Offset(0, r * 0.2),
          width: r * 0.7,
          height: r * 0.55,
        ),
        0.25 * pi,
        0.5 * pi,
        false,
        pen,
      );
  }
}

void _drawHeart(Canvas canvas, Offset c, double size, Color color) {
  final s = size;
  final path = Path()
    ..moveTo(c.dx, c.dy + s * 0.85)
    ..cubicTo(
      c.dx - s * 1.25,
      c.dy + s * 0.1,
      c.dx - s * 0.72,
      c.dy - s * 0.95,
      c.dx,
      c.dy - s * 0.3,
    )
    ..cubicTo(
      c.dx + s * 0.72,
      c.dy - s * 0.95,
      c.dx + s * 1.25,
      c.dy + s * 0.1,
      c.dx,
      c.dy + s * 0.85,
    )
    ..close();
  canvas.drawPath(path, Paint()..color = color);
}

void _drawGlyph(
  Canvas canvas,
  String text,
  Offset center,
  double size,
  Color color,
) {
  final tp = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: size,
        fontWeight: FontWeight.w900,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
}

/// Floating prop beside the character (coins, trophy, warning,
/// question, zzz, heart, bulb, confetti, steam, tears, exclaim,
/// wind, music, arrow, none). 'none' still shows the symbol the
/// action itself implies (love→heart, sleep→zzz, ...).
void _paintProp(
  Canvas canvas,
  AnimationTemplate t,
  AnimationDirection d,
  double time,
) {
  var prop = d.prop.trim().toLowerCase();
  if (prop.isEmpty || prop == 'none') {
    prop = switch (d.action) {
      AnimationAction.love => 'heart',
      AnimationAction.sleep => 'zzz',
      AnimationAction.question => 'question',
      AnimationAction.money => 'coins',
      AnimationAction.success => 'trophy',
      AnimationAction.think => 'bulb',
      AnimationAction.scared => 'warning',
      _ => 'none',
    };
  }
  if (prop == 'none') return;
  final side = (prop == 'arrow' || d.variant.isEven) ? 1.0 : -1.0;
  final floatY = sin(time * 3.2) * 9;
  final c = prop == 'trophy'
      ? Offset(0, -292 + floatY * 0.5) // held overhead
      : Offset(side * 152, -248 + floatY);
  final ink = Color(t.ink);
  final accent = Color(t.accent);
  final primary = Color(t.primary);
  final secondary = Color(t.secondary);

  if (prop.contains('coin') || prop.contains('money')) {
    for (var i = 0; i < 5; i++) {
      final a = time * 2.6 + i * 1.26;
      final cc = c + Offset(cos(a) * 52, sin(a * 1.7) * 40 - (i % 2) * 26);
      canvas.drawCircle(cc, 27, Paint()..color = const Color(0xFFF59E0B));
      canvas.drawCircle(
        cc,
        27,
        Paint()
          ..color = const Color(0xFFB45309)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5,
      );
      canvas.drawCircle(
        cc,
        16,
        Paint()
          ..color = const Color(0xFFFDE68A)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4,
      );
      _drawGlyph(canvas, 'Rs', cc, 19, const Color(0xFF92400E));
    }
  } else if (prop.contains('trophy') || prop.contains('cup')) {
    final gold = Paint()..color = const Color(0xFFF59E0B);
    final cup = Path()
      ..moveTo(c.dx - 42, c.dy - 52)
      ..lineTo(c.dx + 42, c.dy - 52)
      ..quadraticBezierTo(c.dx + 40, c.dy + 18, c.dx, c.dy + 24)
      ..quadraticBezierTo(c.dx - 40, c.dy + 18, c.dx - 42, c.dy - 52)
      ..close();
    canvas.drawPath(cup, gold);
    for (final s in [-1.0, 1.0]) {
      canvas.drawArc(
        Rect.fromCenter(center: c + Offset(s * 48, -30), width: 44, height: 52),
        s < 0 ? 0.5 * pi : -0.5 * pi,
        pi,
        false,
        Paint()
          ..color = const Color(0xFFF59E0B)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 10,
      );
    }
    canvas.drawRect(Rect.fromLTWH(c.dx - 9, c.dy + 22, 18, 30), gold);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(c.dx - 36, c.dy + 50, 72, 16),
        const Radius.circular(6),
      ),
      Paint()..color = const Color(0xFF92400E),
    );
    _drawGlyph(canvas, '★', c + const Offset(0, -18), 44, Colors.white);
    // Sparkles.
    for (var i = 0; i < 4; i++) {
      final a = time * 3 + i * 1.57;
      final sp = c + Offset(cos(a) * 78, -16 + sin(a) * 52);
      _drawGlyph(canvas, '✦', sp, 26, accent);
    }
  } else if (prop.contains('warn') || prop.contains('danger')) {
    final tri = Path()
      ..moveTo(c.dx, c.dy - 58)
      ..lineTo(c.dx + 56, c.dy + 42)
      ..lineTo(c.dx - 56, c.dy + 42)
      ..close();
    canvas.drawPath(tri, Paint()..color = const Color(0xFFFACC15));
    canvas.drawPath(
      tri,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..strokeJoin = StrokeJoin.round,
    );
    _drawGlyph(canvas, '!', c + const Offset(0, 12), 72, ink);
  } else if (prop.contains('question')) {
    canvas.drawCircle(c, 52, Paint()..color = secondary);
    canvas.drawCircle(
      c,
      52,
      Paint()
        ..color = ink.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5,
    );
    _drawGlyph(canvas, '?', c, 76, Color(t.bg));
  } else if (prop.contains('zzz') || prop.contains('sleep')) {
    for (var i = 0; i < 3; i++) {
      final rise = ((time * 0.5 + i / 3) % 1.0);
      _drawGlyph(
        canvas,
        'Z',
        c + Offset(i * 30.0 - 26 + rise * 16, 34 - rise * 92),
        34 + i * 17.0,
        secondary.withValues(alpha: 1 - rise * 0.55),
      );
    }
  } else if (prop.contains('heart') || prop.contains('love')) {
    final pulse = 1 + sin(time * 5) * 0.13;
    _drawHeart(canvas, c, 46 * pulse, const Color(0xFFE11D48));
    _drawHeart(canvas, c + const Offset(-66, 34), 24, const Color(0xFFF472B6));
    _drawHeart(
      canvas,
      c + Offset(62, 42 + sin(time * 4) * 7),
      20,
      const Color(0xFFF9A8D4),
    );
  } else if (prop.contains('bulb') || prop.contains('idea')) {
    final glow = 0.5 + 0.5 * sin(time * 4);
    canvas.drawCircle(
      c,
      66 + glow * 10,
      Paint()..color = const Color(0xFFFDE68A).withValues(alpha: 0.35),
    );
    for (var i = 0; i < 8; i++) {
      final a = i * pi / 4 + time * 0.6;
      canvas.drawLine(
        c + Offset(cos(a) * 58, sin(a) * 58),
        c + Offset(cos(a) * 76, sin(a) * 76),
        Paint()
          ..color = const Color(0xFFF59E0B)
          ..strokeWidth = 7
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.drawCircle(c, 44, Paint()..color = const Color(0xFFFDE047));
    canvas.drawCircle(
      c,
      44,
      Paint()
        ..color = const Color(0xFFB45309)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5,
    );
    // Filament + screw base.
    final fil = Path()
      ..moveTo(c.dx - 14, c.dy + 26)
      ..lineTo(c.dx - 14, c.dy - 4)
      ..lineTo(c.dx, c.dy + 10)
      ..lineTo(c.dx + 14, c.dy - 4)
      ..lineTo(c.dx + 14, c.dy + 26);
    canvas.drawPath(
      fil,
      Paint()
        ..color = const Color(0xFFB45309)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(c.dx - 17, c.dy + 42, 34, 26),
        const Radius.circular(6),
      ),
      Paint()..color = const Color(0xFF9CA3AF),
    );
  } else if (prop.contains('confetti')) {
    final rng = Random(1234);
    final cols = [primary, secondary, accent, const Color(0xFF4ADE80)];
    for (var i = 0; i < 34; i++) {
      final x0 = (rng.nextDouble() - 0.5) * 330;
      final fall =
          ((time * (0.25 + rng.nextDouble() * 0.3) + rng.nextDouble()) % 1.0);
      final pos = Offset(x0, -300 + fall * 330);
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(time * (2 + i % 3) + i);
      canvas.drawRect(
        const Rect.fromLTWH(-9, -5, 18, 10),
        Paint()..color = cols[i % cols.length],
      );
      canvas.restore();
    }
  } else if (prop.contains('steam')) {
    for (var i = 0; i < 3; i++) {
      final x = (i - 1) * 44.0;
      final path = Path()..moveTo(x, -226);
      for (var y = 0.0; y <= 74; y += 10) {
        path.lineTo(x + sin(y / 16 + time * 7 + i * 2) * 11, -226 - y);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = ink.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 8
          ..strokeCap = StrokeCap.round,
      );
    }
  } else if (prop.contains('tear') || prop.contains('rain')) {
    for (var i = 0; i < 6; i++) {
      final fall = ((time * 0.9 + i / 6) % 1.0);
      final pos = c + Offset((i - 2.5) * 34, -70 + fall * 150);
      final drop = Path()
        ..moveTo(pos.dx, pos.dy - 18)
        ..quadraticBezierTo(pos.dx + 13, pos.dy + 8, pos.dx, pos.dy + 16)
        ..quadraticBezierTo(pos.dx - 13, pos.dy + 8, pos.dx, pos.dy - 18)
        ..close();
      canvas.drawPath(
        drop,
        Paint()
          ..color = const Color(0xFF38BDF8).withValues(alpha: 1 - fall * 0.4),
      );
    }
  } else if (prop.contains('exclaim')) {
    _drawGlyph(canvas, '!', c, 118, accent);
    _drawGlyph(canvas, '!', c + const Offset(-58, 26), 64, primary);
    _drawGlyph(canvas, '!', c + const Offset(58, 26), 64, secondary);
  } else if (prop.contains('wind')) {
    for (var i = 0; i < 3; i++) {
      final y = -196.0 + i * 44;
      final shift = sin(time * 9 + i * 2) * 16;
      final path = Path()..moveTo(-196 + shift, y);
      path.quadraticBezierTo(-120 + shift, y - 20, -52 + shift, y);
      canvas.drawPath(
        path,
        Paint()
          ..color = secondary.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 9
          ..strokeCap = StrokeCap.round,
      );
    }
  } else if (prop.contains('music') || prop.contains('note')) {
    _drawGlyph(canvas, '♪', c, 96, accent);
    _drawGlyph(
      canvas,
      '♫',
      c + Offset(-72, 44 + sin(time * 5) * 8),
      62,
      primary,
    );
    _drawGlyph(
      canvas,
      '♪',
      c + Offset(70, 52 - sin(time * 4.4) * 8),
      54,
      secondary,
    );
  } else if (prop.contains('arrow')) {
    final bobX = sin(time * 6).abs() * 18;
    final start = Offset(112 + bobX, -196);
    final end = Offset(206 + bobX, -196);
    final pen = Paint()
      ..color = accent
      ..strokeWidth = 16
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(start, end, pen);
    canvas.drawLine(end, end + const Offset(-34, -26), pen);
    canvas.drawLine(end, end + const Offset(-34, 26), pen);
  }
  // Unknown prop strings draw nothing rather than breaking a frame.
}

// ---------------------------------------------------------------- caption

/// Urdu caption band inside the frame (burned in at export,
/// same in preview). Style/colours reuse caption_styles.dart
/// (Nigraan karaoke: white words, spoken part highlighted).
void _paintCaption(Canvas canvas, AnimationFrame frame) {
  final text = frame.caption.trim();
  if (text.isEmpty) return;
  const w = animationWidth * 1.0;
  const h = animationHeight * 1.0;
  final style = CaptionStyles.all.first; // nigraan karaoke
  final isUrdu = RegExp(r'[\u0600-\u06FF]').hasMatch(text);

  final tp = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: Color(style.textColor),
        fontSize: isUrdu ? 44 : 42,
        fontWeight: FontWeight.w800,
        fontFamily: isUrdu ? 'JameelNooriNastaleeqKasheeda' : null,
        // System Urdu fonts as fallback if the bundled face
        // fails to load on a device.
        fontFamilyFallback: isUrdu
            ? const ['Noto Nastaliq Urdu', 'Noto Naskh Arabic', 'sans-serif']
            : null,
        height: isUrdu ? 1.7 : 1.25,
        shadows: const [
          Shadow(color: Colors.black, blurRadius: 6, offset: Offset(0, 2)),
        ],
      ),
    ),
    textAlign: TextAlign.center,
    textDirection: isUrdu ? TextDirection.rtl : TextDirection.ltr,
    maxLines: 3,
  )..layout(maxWidth: w - 110);

  final bandH = tp.height + 44;
  final bandTop = h - bandH - 92;
  // Karaoke progress bar in the highlight colour.
  final band = RRect.fromRectAndRadius(
    Rect.fromLTWH(36, bandTop, w - 72, bandH),
    const Radius.circular(26),
  );
  canvas.drawRRect(band, Paint()..color = Colors.black.withValues(alpha: 0.62));
  final progressW = (w - 72) * frame.sceneProgress.clamp(0.0, 1.0);
  canvas.save();
  canvas.clipRRect(band);
  canvas.drawRect(
    Rect.fromLTWH(36, bandTop + bandH - 10, progressW, 10),
    Paint()..color = Color(style.highlightColor),
  );
  canvas.restore();
  tp.paint(canvas, Offset((w - tp.width) / 2, bandTop + 20));
}

/// Render one export frame to raw RGBA bytes (720×1280).
Future<Uint8List> renderAnimationFrameRgba(AnimationFrame frame) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  paintAnimationFrame(
    canvas,
    const Size(animationWidth * 1.0, animationHeight * 1.0),
    frame,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(animationWidth, animationHeight);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  if (data == null) throw StateError('frame render failed');
  return data.buffer.asUint8List();
}

/// Render one export frame to PNG bytes (720×1280).
///
/// Primary export path (v1.0.27 mux fix): frames go to disk as a
/// PNG sequence and ONE ffmpeg encode makes the final MP4 — no
/// native MediaCodec/MediaMuxer silent.mp4 in between, whose
/// possibly-invalid output made every mux attempt fail on phone.
Future<Uint8List> renderAnimationFramePng(AnimationFrame frame) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  paintAnimationFrame(
    canvas,
    const Size(animationWidth * 1.0, animationHeight * 1.0),
    frame,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(animationWidth, animationHeight);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw StateError('frame render failed');
    return data.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

/// RGBA → YUV420 planar (BT.601 limited range), the input the
/// native MediaCodec encoder consumes plane by plane.
({Uint8List y, Uint8List u, Uint8List v}) rgbaToYuv420(
  Uint8List rgba,
  int width,
  int height,
) {
  final ySize = width * height;
  final uvW = width ~/ 2;
  final uvH = height ~/ 2;
  final y = Uint8List(ySize);
  final u = Uint8List(uvW * uvH);
  final v = Uint8List(uvW * uvH);
  for (var row = 0; row < height; row++) {
    final rowOff = row * width;
    for (var col = 0; col < width; col++) {
      final i = (rowOff + col) * 4;
      final r = rgba[i];
      final g = rgba[i + 1];
      final b = rgba[i + 2];
      y[rowOff + col] = ((66 * r + 129 * g + 25 * b + 128) >> 8) + 16;
      if (row.isEven && col.isEven) {
        final uvIndex = (row ~/ 2) * uvW + (col ~/ 2);
        u[uvIndex] = ((-38 * r - 74 * g + 112 * b + 128) >> 8) + 128;
        v[uvIndex] = ((112 * r - 94 * g - 18 * b + 128) >> 8) + 128;
      }
    }
  }
  return (y: y, u: u, v: v);
}
