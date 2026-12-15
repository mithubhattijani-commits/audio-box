/// Timeline edit plan (v1.0.27), OpenCut-inspired, own implementation.
///
/// OpenCut (OpenCut-app/OpenCut, MIT) is a browser/TypeScript editor
/// being rewritten in Rust; its code cannot run inside this Flutter
/// app and the classic repo is archived. What fits Magic Box is its
/// editing model — multi-clip timeline, trim, split, ripple delete,
/// speed, volume, fades, transitions — expressed as a pure-Dart plan
/// that renders with the ffmpeg the app already ships (no new
/// dependency, ~0 APK size). Urdu text overlays stay with the
/// existing ASS caption burn-in, which shapes Urdu correctly;
/// ffmpeg drawtext does not, so this plan carries no text track.
enum TimelineTransition { none, fade, dissolve, wipeLeft, slideLeft }

extension TimelineTransitionXfade on TimelineTransition {
  String get xfadeName => switch (this) {
    TimelineTransition.none => 'fade',
    TimelineTransition.fade => 'fade',
    TimelineTransition.dissolve => 'dissolve',
    TimelineTransition.wipeLeft => 'wipeleft',
    TimelineTransition.slideLeft => 'slideleft',
  };
}

/// One clip on the timeline: a trimmed piece of a source video.
class TimelineClip {
  final String id;
  final String sourcePath;

  /// Trim window inside the source, in seconds.
  final double sourceStart;
  final double sourceEnd;

  /// Playback speed (0.25–4.0). Pitch is kept via atempo.
  final double speed;

  /// Audio gain 0.0–2.0 (1.0 = original). [muted] wins over volume.
  final double volume;
  final bool muted;

  /// Audio fade lengths in timeline seconds (0 = none).
  final double fadeInSeconds;
  final double fadeOutSeconds;

  /// Transition into the NEXT clip (ignored on the last clip).
  final TimelineTransition transitionToNext;
  final double transitionSeconds;

  const TimelineClip({
    required this.id,
    required this.sourcePath,
    required this.sourceStart,
    required this.sourceEnd,
    this.speed = 1.0,
    this.volume = 1.0,
    this.muted = false,
    this.fadeInSeconds = 0,
    this.fadeOutSeconds = 0,
    this.transitionToNext = TimelineTransition.none,
    this.transitionSeconds = 0.5,
  });

  double get sourceDuration => sourceEnd - sourceStart;

  /// Duration this clip occupies on the timeline (speed applied).
  double get timelineDuration => sourceDuration / speed;

  TimelineClip copyWith({
    String? id,
    double? sourceStart,
    double? sourceEnd,
    double? speed,
    double? volume,
    bool? muted,
    double? fadeInSeconds,
    double? fadeOutSeconds,
    TimelineTransition? transitionToNext,
    double? transitionSeconds,
  }) {
    return TimelineClip(
      id: id ?? this.id,
      sourcePath: sourcePath,
      sourceStart: sourceStart ?? this.sourceStart,
      sourceEnd: sourceEnd ?? this.sourceEnd,
      speed: speed ?? this.speed,
      volume: volume ?? this.volume,
      muted: muted ?? this.muted,
      fadeInSeconds: fadeInSeconds ?? this.fadeInSeconds,
      fadeOutSeconds: fadeOutSeconds ?? this.fadeOutSeconds,
      transitionToNext: transitionToNext ?? this.transitionToNext,
      transitionSeconds: transitionSeconds ?? this.transitionSeconds,
    );
  }
}

/// An ordered clip list plus the output canvas. Immutable: every edit
/// returns a new plan, so undo is just keeping the old plan.
class TimelineEditPlan {
  final List<TimelineClip> clips;
  final int canvasWidth;
  final int canvasHeight;
  final int fps;

  const TimelineEditPlan({
    required this.clips,
    this.canvasWidth = 1080,
    this.canvasHeight = 1920,
    this.fps = 30,
  });

  /// Overlap a clip's transition eats into the next clip (0 = butt cut).
  double _overlapAfter(int i) {
    if (i >= clips.length - 1) return 0;
    final c = clips[i];
    if (c.transitionToNext == TimelineTransition.none) return 0;
    final maxOverlap = [
      c.timelineDuration,
      clips[i + 1].timelineDuration,
    ].reduce((a, b) => a < b ? a : b);
    return c.transitionSeconds.clamp(0.05, maxOverlap * 0.9);
  }

  /// Timeline start second of clip [i] (transitions overlap).
  double startOf(int i) {
    var t = 0.0;
    for (var k = 0; k < i; k++) {
      t += clips[k].timelineDuration - _overlapAfter(k);
    }
    return t;
  }

  double get totalDuration => clips.isEmpty
      ? 0
      : startOf(clips.length - 1) + clips.last.timelineDuration;

  /// Human-readable problems; empty = renderable.
  List<String> validate() {
    final problems = <String>[];
    if (clips.isEmpty) problems.add('Timeline khali hai — clip add karen.');
    if (canvasWidth <= 0 ||
        canvasHeight <= 0 ||
        canvasWidth.isOdd ||
        canvasHeight.isOdd) {
      problems.add('Canvas size even hona chahiye (maslan 1080x1920).');
    }
    for (final c in clips) {
      if (c.sourcePath.isEmpty) problems.add('Clip ${c.id}: file missing hai.');
      if (c.sourceEnd <= c.sourceStart) {
        problems.add('Clip ${c.id}: trim end, start se pehle hai.');
      }
      if (c.speed < 0.25 || c.speed > 4.0) {
        problems.add('Clip ${c.id}: speed 0.25x–4x ke andar rakhen.');
      }
      if (c.volume < 0 || c.volume > 2.0) {
        problems.add('Clip ${c.id}: volume 0–200% ke andar rakhen.');
      }
    }
    return problems;
  }

  /// Split the clip under timeline second [at] into two clips.
  /// Returns this plan unchanged when [at] is on a boundary/outside.
  TimelineEditPlan splitAt(double at) {
    for (var i = 0; i < clips.length; i++) {
      final start = startOf(i);
      final c = clips[i];
      final local = at - start;
      if (local <= 0.05 || local >= c.timelineDuration - 0.05) continue;
      final cut = c.sourceStart + local * c.speed;
      final first = c.copyWith(sourceEnd: cut);
      final second = c.copyWith(
        id: '${c.id}_b',
        sourceStart: cut,
        fadeInSeconds: 0,
      );
      return _withClips([
        ...clips.sublist(0, i),
        first,
        second,
        ...clips.sublist(i + 1),
      ]);
    }
    return this;
  }

  /// Ripple delete: remove clip [i], later clips close the gap
  /// (their timeline starts are derived, so nothing else to fix).
  TimelineEditPlan rippleDelete(int i) {
    if (i < 0 || i >= clips.length) return this;
    return _withClips([...clips]..removeAt(i));
  }

  TimelineEditPlan move(int from, int to) {
    if (from < 0 || from >= clips.length || to < 0 || to >= clips.length) {
      return this;
    }
    final next = [...clips];
    next.insert(to, next.removeAt(from));
    return _withClips(next);
  }

  TimelineEditPlan replaceClip(int i, TimelineClip clip) {
    if (i < 0 || i >= clips.length) return this;
    final next = [...clips];
    next[i] = clip;
    return _withClips(next);
  }

  TimelineEditPlan _withClips(List<TimelineClip> next) => TimelineEditPlan(
    clips: next,
    canvasWidth: canvasWidth,
    canvasHeight: canvasHeight,
    fps: fps,
  );

  static String _n(double v) => v.toStringAsFixed(3);

  /// atempo only accepts 0.5–2.0 per filter; chain for wider speeds.
  static List<String> _atempoChain(double speed) {
    final parts = <String>[];
    var remaining = speed;
    while (remaining > 2.0) {
      parts.add('atempo=2.0');
      remaining /= 2.0;
    }
    while (remaining < 0.5) {
      parts.add('atempo=0.5');
      remaining /= 0.5;
    }
    parts.add('atempo=${_n(remaining)}');
    return parts;
  }

  /// Full ffmpeg argument list rendering this plan to [outputPath].
  /// Every clip is normalised to the canvas (scale + pad, no crop, so
  /// nothing is cut off) with silent audio filled in when a source
  /// has no audio track is NOT assumed — callers must pass clips with
  /// audio, or set [assumeAudio] false to render video-only.
  List<String> buildFfmpegArgs(String outputPath, {bool assumeAudio = true}) {
    final problems = validate();
    if (problems.isNotEmpty) {
      throw ArgumentError(problems.join(' '));
    }
    final args = <String>['-y'];
    for (final c in clips) {
      args.addAll(['-i', c.sourcePath]);
    }
    final filters = <String>[];
    for (var i = 0; i < clips.length; i++) {
      final c = clips[i];
      final v = StringBuffer(
        '[$i:v]trim=start=${_n(c.sourceStart)}:end=${_n(c.sourceEnd)},'
        'setpts=(PTS-STARTPTS)/${_n(c.speed)},'
        'scale=$canvasWidth:$canvasHeight:force_original_aspect_ratio=decrease,'
        'pad=$canvasWidth:$canvasHeight:(ow-iw)/2:(oh-ih)/2,'
        'fps=$fps,format=yuv420p,setsar=1[v$i]',
      );
      filters.add(v.toString());
      if (assumeAudio) {
        final a = StringBuffer(
          '[$i:a]atrim=start=${_n(c.sourceStart)}:end=${_n(c.sourceEnd)},'
          'asetpts=PTS-STARTPTS',
        );
        if (c.speed != 1.0) a.write(',${_atempoChain(c.speed).join(',')}');
        a.write(',aresample=48000');
        if (c.muted || c.volume == 0) {
          a.write(',volume=0');
        } else if (c.volume != 1.0) {
          a.write(',volume=${_n(c.volume)}');
        }
        if (c.fadeInSeconds > 0) {
          a.write(',afade=t=in:st=0:d=${_n(c.fadeInSeconds)}');
        }
        if (c.fadeOutSeconds > 0) {
          final st = c.timelineDuration - c.fadeOutSeconds;
          if (st > 0) {
            a.write(',afade=t=out:st=${_n(st)}:d=${_n(c.fadeOutSeconds)}');
          }
        }
        a.write('[a$i]');
        filters.add(a.toString());
      }
    }

    if (clips.length == 1) {
      filters.add('[v0]null[vout]');
      if (assumeAudio) filters.add('[a0]anull[aout]');
    } else {
      // Chain xfade/acrossfade where a transition is set, concat the
      // butt cuts. xfade offset = timeline start of the next clip.
      var vLabel = 'v0';
      var aLabel = 'a0';
      var joinedDuration = clips[0].timelineDuration;
      for (var i = 1; i < clips.length; i++) {
        final prev = clips[i - 1];
        final overlap = _overlapAfter(i - 1);
        final vNext = i == clips.length - 1 ? 'vout' : 'vx$i';
        final aNext = i == clips.length - 1 ? 'aout' : 'ax$i';
        if (overlap > 0) {
          final offset = joinedDuration - overlap;
          filters.add(
            '[$vLabel][v$i]xfade=transition=${prev.transitionToNext.xfadeName}'
            ':duration=${_n(overlap)}:offset=${_n(offset)}[$vNext]',
          );
          if (assumeAudio) {
            filters.add('[$aLabel][a$i]acrossfade=d=${_n(overlap)}[$aNext]');
          }
          joinedDuration += clips[i].timelineDuration - overlap;
        } else {
          filters.add('[$vLabel][v$i]concat=n=2:v=1:a=0[$vNext]');
          if (assumeAudio) {
            filters.add('[$aLabel][a$i]concat=n=2:v=0:a=1[$aNext]');
          }
          joinedDuration += clips[i].timelineDuration;
        }
        vLabel = vNext;
        aLabel = aNext;
      }
    }

    args.addAll([
      '-filter_complex',
      filters.join(';'),
      '-map',
      '[vout]',
      if (assumeAudio) ...['-map', '[aout]'],
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '23',
      if (assumeAudio) ...['-c:a', 'aac', '-b:a', '160k'],
      '-movflags',
      '+faststart',
      outputPath,
    ]);
    return args;
  }
}
