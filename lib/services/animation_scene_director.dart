/// Picks a character action, facial expression and prop for one animation
/// scene from its caption text.
///
/// Captions may be Urdu script, Roman Urdu or English. Strong content
/// keywords (money, danger, success, ...) win first; a bare question mark
/// only decides when nothing stronger matched. When no keyword matches, a
/// deterministic fallback cycle (seeded by the caption hash plus the scene
/// index) rotates poses so consecutive scenes never look identical.
enum AnimationAction {
  celebrate,
  money,
  scared,
  think,
  question,
  success,
  sleep,
  run,
  love,
  sad,
  angry,
  surprise,
  point,
  dance,
  wave,
}

enum AnimationExpression {
  happy,
  scared,
  think,
  sleepy,
  sad,
  angry,
  surprised,
  love,
  neutral,
}

class AnimationDirection {
  final AnimationAction action;
  final AnimationExpression expression;

  /// Prop identifier for the renderer, e.g. 'coins', 'trophy', 'none'.
  final String prop;

  /// Deterministic pose variant, always in 0..3.
  final int variant;

  const AnimationDirection({
    required this.action,
    required this.expression,
    required this.prop,
    required this.variant,
  });

  @override
  bool operator ==(Object other) =>
      other is AnimationDirection &&
      other.action == action &&
      other.expression == expression &&
      other.prop == prop &&
      other.variant == variant;

  @override
  int get hashCode => Object.hash(action, expression, prop, variant);

  @override
  String toString() =>
      'AnimationDirection($action, $expression, prop: $prop, variant: $variant)';
}

class _Rule {
  final AnimationAction action;
  final AnimationExpression expression;
  final String prop;

  /// Latin-script stems: a token starting with the stem matches
  /// (e.g. 'celebrat' matches celebrate / celebration).
  final List<String> latinStems;

  /// Latin-script whole tokens only (avoids 'win' matching 'window').
  final List<String> latinExact;

  /// Urdu-script stems: a token starting with the stem matches
  /// (e.g. 'جیت' matches جیتا / جیتے).
  final List<String> urduStems;

  /// Urdu-script whole tokens only (avoids 'سو' matching سوچ / سونا).
  final List<String> urduExact;

  const _Rule(
    this.action,
    this.expression,
    this.prop, {
    this.latinStems = const [],
    this.latinExact = const [],
    this.urduStems = const [],
    this.urduExact = const [],
  });

  bool matches(Set<String> tokens) {
    for (final token in tokens) {
      if (latinExact.contains(token) || urduExact.contains(token)) {
        return true;
      }
      for (final stem in latinStems) {
        if (token.startsWith(stem)) return true;
      }
      for (final stem in urduStems) {
        if (token.startsWith(stem)) return true;
      }
    }
    return false;
  }
}

class AnimationSceneDirector {
  AnimationSceneDirector._();

  /// Priority order: strong content keywords first, question last so a
  /// lone '?' / '؟' never overrides a real topic in the caption.
  static const List<_Rule> _rules = [
    _Rule(
      AnimationAction.money,
      AnimationExpression.happy,
      'coins',
      latinStems: ['pais', 'rupay', 'rupee', 'money', 'kamay', 'kamao', 'cash'],
      urduStems: ['پیس', 'روپ', 'کمایا', 'کمائی', 'پیسے'],
    ),
    _Rule(
      AnimationAction.scared,
      AnimationExpression.scared,
      'warning',
      latinStems: ['khatra', 'khatarnak', 'danger', 'darr', 'scared', 'fear'],
      latinExact: ['dar'],
      urduStems: ['خطر', 'ڈر'],
    ),
    _Rule(
      AnimationAction.success,
      AnimationExpression.happy,
      'trophy',
      latinStems: ['kamyab', 'jeet', 'success', 'winner', 'winning'],
      latinExact: ['win', 'won'],
      urduStems: ['کامیاب', 'جیت'],
    ),
    _Rule(
      AnimationAction.celebrate,
      AnimationExpression.happy,
      'confetti',
      latinStems: ['khush', 'celebrat', 'mubarak'],
      urduStems: ['خوش', 'مبارک'],
    ),
    _Rule(
      AnimationAction.love,
      AnimationExpression.love,
      'heart',
      latinStems: ['mohabbat', 'muhabbat', 'love', 'pyar', 'ishq'],
      urduStems: ['محبت', 'پیار', 'عشق'],
      urduExact: ['دل', 'دلوں'],
    ),
    _Rule(
      AnimationAction.angry,
      AnimationExpression.angry,
      'steam',
      latinStems: ['gussa', 'angry', 'naraz'],
      urduStems: ['غص', 'ناراض'],
    ),
    _Rule(
      AnimationAction.sad,
      AnimationExpression.sad,
      'tears',
      latinStems: ['dukh', 'udaas'],
      latinExact: ['sad', 'sadly', 'sadness'],
      urduStems: ['دکھ', 'غم', 'اداس'],
    ),
    _Rule(
      AnimationAction.surprise,
      AnimationExpression.surprised,
      'exclaim',
      latinStems: ['hairan', 'hairat', 'surpris'],
      latinExact: ['wow'],
      urduStems: ['حیران', 'حیرت'],
    ),
    _Rule(
      AnimationAction.think,
      AnimationExpression.think,
      'bulb',
      latinStems: ['soch', 'think', 'idea'],
      urduStems: ['سوچ', 'خیال'],
    ),
    _Rule(
      AnimationAction.sleep,
      AnimationExpression.sleepy,
      'zzz',
      latinStems: ['neend', 'sleep', 'sojao', 'soja'],
      urduStems: ['نیند'],
      urduExact: ['سو', 'سویا', 'سوئے', 'سوئی'],
    ),
    _Rule(
      AnimationAction.run,
      AnimationExpression.neutral,
      'wind',
      latinStems: ['bhag', 'bhaag', 'daud'],
      latinExact: ['run', 'runs', 'running'],
      urduStems: ['دوڑ', 'بھاگ'],
    ),
    _Rule(
      AnimationAction.dance,
      AnimationExpression.happy,
      'music',
      latinStems: ['nach', 'danc'],
      urduStems: ['ناچ'],
    ),
    _Rule(
      AnimationAction.point,
      AnimationExpression.neutral,
      'arrow',
      latinStems: ['dekh', 'yahan', 'idhar', 'point'],
      urduStems: ['دیکھ'],
      urduExact: ['یہاں', 'ادھر'],
    ),
    _Rule(
      AnimationAction.question,
      AnimationExpression.neutral,
      'question',
      latinStems: ['sawal', 'question'],
      latinExact: ['why'],
      urduStems: ['سوال'],
      urduExact: ['کیا', 'کیوں'],
    ),
  ];

  /// Fallback poses, rotated by (caption hash + sceneIndex) so the same
  /// caption always directs the same way, but neighbouring scenes differ.
  static const List<_Rule> _fallbackCycle = [
    _Rule(AnimationAction.wave, AnimationExpression.happy, 'none'),
    _Rule(AnimationAction.point, AnimationExpression.neutral, 'arrow'),
    _Rule(AnimationAction.think, AnimationExpression.think, 'bulb'),
    _Rule(AnimationAction.dance, AnimationExpression.happy, 'music'),
    _Rule(AnimationAction.celebrate, AnimationExpression.happy, 'confetti'),
  ];

  static AnimationDirection direct(String caption, int sceneIndex) {
    final normalized = caption.trim().toLowerCase();
    final hash = _stableHash(normalized);
    final variant = ((hash >> 3) + sceneIndex) % 4;

    final tokens = normalized
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((t) => t.isNotEmpty)
        .toSet();

    for (final rule in _rules) {
      if (rule.matches(tokens)) {
        return AnimationDirection(
          action: rule.action,
          expression: rule.expression,
          prop: rule.prop,
          variant: variant,
        );
      }
    }

    // A bare question mark is the weakest signal of all.
    if (normalized.contains('?') || normalized.contains('؟')) {
      return AnimationDirection(
        action: AnimationAction.question,
        expression: AnimationExpression.neutral,
        prop: 'question',
        variant: variant,
      );
    }

    final fallback =
        _fallbackCycle[(hash + sceneIndex) % _fallbackCycle.length];
    return AnimationDirection(
      action: fallback.action,
      expression: fallback.expression,
      prop: fallback.prop,
      variant: variant,
    );
  }

  /// FNV-1a over runes: stable across runs and platforms, unlike
  /// [String.hashCode] which is only guaranteed within one run.
  static int _stableHash(String text) {
    var hash = 0x811c9dc5;
    for (final rune in text.runes) {
      hash ^= rune;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }
}
