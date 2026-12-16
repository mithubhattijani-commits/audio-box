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

  // Background gradient.
  final bgPaint = Paint()
    ..shader = ui.Gradient.linear(const Offset(0, 0), const Offset(0, h), [
      Color(t.bg),
      Color(t.bg2),
    ]);
  canvas.drawRect(const Rect.fromLTWH(0, 0, w, h), bgPaint);

  if (t.family == AnimationFamily.iso3d) {
    _paintIso(canvas, t, rng, time, enter);
  } else {
    _paintFlat(canvas, t, rng, time, enter);
  }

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
) {
  const w = animationWidth * 1.0;
  const h = animationHeight * 1.0;
  final primary = Color(t.primary);
  final secondary = Color(t.secondary);
  final accent = Color(t.accent);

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
    if (t.motif == 'collage' || t.motif == 'steps') {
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

  // Character walking/bobbing on the ground, left→right drift.
  final cx = w * (0.30 + 0.40 * enter);
  final bob = sin(time * 6).abs() * -12;
  _paintCharacter(canvas, t, Offset(cx, groundY + 56 + bob), 1.0, time);
}


// ------------------------------------------------- HyperFrames v1.0.25
void _motifNews(Canvas canvas, AnimationTemplate t, Offset c, double time) {
  // Breaking-news banner bars + live dot.
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromCenter(center: c + const Offset(0, -70), width: 520, height: 120),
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
      Paint()..color = Color(i == 1 ? t.accent : t.secondary).withValues(alpha: 0.9),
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
    canvas.drawPath(path, Paint()..color = Color(cols[i]).withValues(alpha: 0.92));
    canvas.restore();
  }
  canvas.drawCircle(c + const Offset(150, -150), 52, Paint()..color = Color(t.accent));
}

void _motifOrbit(Canvas canvas, AnimationTemplate t, Offset c, double time) {
  canvas.drawCircle(c, 86, Paint()..color = Color(t.primary));
  canvas.drawCircle(c + const Offset(-26, -22), 26, Paint()..color = Color(t.accent));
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
    canvas.drawCircle(Offset(c.dx, y), 27 * pulse, Paint()..color = Color(cols[i]));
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

  // Character on the island, hopping in place.
  final hop = sin(time * 5).abs() * -16;
  final feet = _iso(0.9, 1.1, 0, origin, tile) + Offset(0, hop);
  _paintCharacter(canvas, t, feet, 0.92, time);
}

// ---------------------------------------------------------------- character

void _paintCharacter(
  Canvas canvas,
  AnimationTemplate t,
  Offset feet,
  double scale,
  double time,
) {
  final primary = Color(t.primary);
  final secondary = Color(t.secondary);
  final accent = Color(t.accent);
  final ink = Color(t.ink);
  final swing = sin(time * 6) * 0.5;
  canvas.save();
  canvas.translate(feet.dx, feet.dy);
  canvas.scale(scale);
  // Shadow.
  canvas.drawOval(
    Rect.fromCenter(center: const Offset(0, 6), width: 110, height: 26),
    Paint()..color = Colors.black.withValues(alpha: 0.18),
  );

  switch (t.character) {
    case 'stick':
      final pen = Paint()
        ..color = ink
        ..strokeWidth = 13
        ..strokeCap = StrokeCap.round;
      canvas.drawCircle(
        const Offset(0, -168),
        34,
        pen..style = PaintingStyle.stroke,
      );
      canvas.drawLine(const Offset(0, -134), const Offset(0, -58), pen);
      canvas.drawLine(
        const Offset(0, -116),
        Offset(-52, -76 + swing * 26),
        pen,
      );
      canvas.drawLine(const Offset(0, -116), Offset(52, -76 - swing * 26), pen);
      canvas.drawLine(const Offset(0, -58), Offset(-40 + swing * 30, 0), pen);
      canvas.drawLine(const Offset(0, -58), Offset(40 - swing * 30, 0), pen);
    case 'blocky':
      // Legs, torso, arms, square head (minecraft/roblox/zackd).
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

      box(Rect.fromLTWH(-34 + swing * 10, -62, 30, 62), secondary);
      box(Rect.fromLTWH(4 - swing * 10, -62, 30, 62), _shade(secondary, 0.85));
      box(const Rect.fromLTWH(-40, -142, 80, 82), primary);
      box(Rect.fromLTWH(-68, -140 + swing * 14, 26, 74), _shade(primary, 0.85));
      box(Rect.fromLTWH(42, -140 - swing * 14, 26, 74), _shade(primary, 0.85));
      box(const Rect.fromLTWH(-38, -218, 76, 76), accent);
      // Eyes + smile.
      canvas.drawRect(
        const Rect.fromLTWH(-22, -190, 12, 16),
        Paint()..color = ink,
      );
      canvas.drawRect(
        const Rect.fromLTWH(10, -190, 12, 16),
        Paint()..color = ink,
      );
      canvas.drawRect(
        const Rect.fromLTWH(-14, -162, 28, 7),
        Paint()..color = ink,
      );
    case 'capsule':
      // Rounded body + head.
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(-44, -150, 88, 150),
          const Radius.circular(44),
        ),
        Paint()..color = primary,
      );
      canvas.drawCircle(const Offset(0, -168), 42, Paint()..color = accent);
      canvas.drawCircle(const Offset(-14, -176), 6, Paint()..color = ink);
      canvas.drawCircle(const Offset(14, -176), 6, Paint()..color = ink);
      canvas.drawArc(
        Rect.fromCenter(center: const Offset(0, -160), width: 40, height: 30),
        0.25,
        2.6,
        false,
        Paint()
          ..color = ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round,
      );
      // Waving arm.
      final wave = sin(time * 7) * 0.45;
      canvas.drawLine(
        const Offset(40, -118),
        Offset(40 + cos(-0.9 + wave) * 62, -118 + sin(-0.9 + wave) * 62),
        Paint()
          ..color = primary
          ..strokeWidth = 20
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawLine(
        const Offset(-40, -118),
        Offset(-84, -70 + swing * 18),
        Paint()
          ..color = primary
          ..strokeWidth = 20
          ..strokeCap = StrokeCap.round,
      );
    default: // round (kurzgesagt bird-ish / anthropic orb)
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
      canvas.drawCircle(
        const Offset(-6, -134),
        17,
        Paint()..color = Colors.white,
      );
      canvas.drawCircle(const Offset(-2, -134), 8, Paint()..color = ink);
      // Wing flap + feet.
      canvas.save();
      canvas.translate(-52, -92);
      canvas.rotate(-0.5 + sin(time * 8) * 0.35);
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(-34, 0), width: 84, height: 40),
        Paint()..color = secondary,
      );
      canvas.restore();
      final foot = Paint()
        ..color = accent
        ..strokeWidth = 9
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(-24 + swing * 16, -16),
        Offset(-24 + swing * 16, 2),
        foot,
      );
      canvas.drawLine(
        Offset(24 - swing * 16, -16),
        Offset(24 - swing * 16, 2),
        foot,
      );
  }
  canvas.restore();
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
