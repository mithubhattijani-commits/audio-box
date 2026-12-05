import 'dart:async';

import 'package:flutter/material.dart';

import '../services/caption_styles.dart';
import 'styled_caption_text.dart';

/// Style picker for the caption tools (v1.0.6, presets + FX + dark
/// editor look in v1.0.10): a horizontal row of style cards, each
/// with a LIVE animated preview (the sample line plays through its
/// words so the user sees the karaoke / pop / typewriter motion
/// before picking), plus the controls underneath: position (Top /
/// Middle / Bottom), size (S / M / L) and highlight colour dots.
/// [dark] renders the panel in the Caption Studio dark editor look
/// (mockup v3): white labels, red selected border.
class CaptionStylePicker extends StatelessWidget {
  final CaptionStyle selected;
  final ValueChanged<CaptionStyle> onStyleSelected;
  final String lang;
  final bool dark;
  final bool proUnlocked;

  const CaptionStylePicker({
    super.key,
    required this.selected,
    required this.onStyleSelected,
    required this.lang,
    this.dark = false,
    this.proUnlocked = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          lang == 'ur' ? 'کیپشن اسٹائل' : 'Caption style',
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(color: dark ? Colors.white : null),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 118,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: CaptionStyles.all.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, i) {
              final style = CaptionStyles.all[i];
              final isSelected = style.id == selected.id;
              return _StyleCard(
                style: style,
                lang: lang,
                isSelected: isSelected,
                dark: dark,
                proUnlocked: proUnlocked,
                onTap: () => onStyleSelected(style),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// One-tap preset row (v1.0.10): Nigraan News / TikTok Bold / Clean.
/// Tapping a preset applies its whole look (style + position + size
/// + font + highlight + FX) via [onPresetSelected].
class CaptionPresetPicker extends StatelessWidget {
  final String selectedPresetId;
  final ValueChanged<CaptionPreset> onPresetSelected;
  final String lang;
  final bool dark;
  final bool proUnlocked;

  const CaptionPresetPicker({
    super.key,
    required this.selectedPresetId,
    required this.onPresetSelected,
    required this.lang,
    this.dark = false,
    this.proUnlocked = false,
  });

  @override
  Widget build(BuildContext context) {
    final labelColor = dark ? Colors.white70 : Colors.black87;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          lang == 'ur' ? 'پری سیٹ' : 'Presets',
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(color: dark ? Colors.white : null),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 48,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: CaptionPresets.all.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final preset = CaptionPresets.all[i];
              final selected = selectedPresetId == preset.id;
              final proLabel = preset.requiresPro
                  ? (proUnlocked ? ' • PRO' : ' • PRO 50')
                  : '';
              return ChoiceChip(
                label: Text(
                  '${lang == 'ur' ? preset.nameUr : preset.nameEn}$proLabel',
                  style: TextStyle(
                    color: selected ? Colors.white : labelColor,
                    fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
                selected: selected,
                selectedColor: Colors.red,
                backgroundColor: dark ? Colors.white12 : Colors.grey.shade200,
                side: BorderSide(
                  color: selected
                      ? Colors.red
                      : (dark ? Colors.white24 : Colors.grey.shade300),
                ),
                onSelected: (_) => onPresetSelected(preset),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Font choices as their own clear horizontal option row.
class CaptionFontPicker extends StatelessWidget {
  final CaptionFont font;
  final ValueChanged<CaptionFont> onFontChanged;
  final String lang;
  final bool dark;
  final bool proUnlocked;

  const CaptionFontPicker({
    super.key,
    required this.font,
    required this.onFontChanged,
    required this.lang,
    this.dark = false,
    this.proUnlocked = false,
  });

  @override
  Widget build(BuildContext context) {
    final labelColor = dark ? Colors.white : Colors.black87;
    final fonts = CaptionFonts.forLang(lang);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          lang == 'ur' ? 'فونٹ' : 'Font',
          style: TextStyle(color: labelColor, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 54,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: fonts.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final f = fonts[i];
              final selected = font.id == f.id;
              final proLabel = f.isPro
                  ? (proUnlocked ? ' • PRO' : ' • PRO 50')
                  : '';
              return GestureDetector(
                onTap: () => onFontChanged(f),
                child: Container(
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: selected
                        ? (dark ? Colors.white24 : Colors.black12)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: selected
                          ? (dark ? Colors.white : Colors.black87)
                          : (dark ? Colors.white30 : Colors.grey.shade400),
                      width: selected ? 2 : 1,
                    ),
                  ),
                  child: Text(
                    '${lang == 'ur' ? f.nameUr : f.nameEn}$proLabel',
                    style: TextStyle(
                      fontFamily: f.family,
                      fontSize: 15,
                      color: labelColor,
                      fontWeight: selected
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class CaptionPositionPicker extends StatelessWidget {
  final CaptionPosition position;
  final ValueChanged<CaptionPosition> onPositionChanged;
  final String lang;
  final bool dark;

  const CaptionPositionPicker({
    super.key,
    required this.position,
    required this.onPositionChanged,
    required this.lang,
    this.dark = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          lang == 'ur' ? 'جگہ' : 'Position',
          style: TextStyle(
            color: dark ? Colors.white : Colors.black87,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        SegmentedButton<CaptionPosition>(
          segments: [
            ButtonSegment(
              value: CaptionPosition.top,
              icon: const Icon(Icons.vertical_align_top),
              label: Text(lang == 'ur' ? 'اوپر' : 'Top'),
            ),
            ButtonSegment(
              value: CaptionPosition.middle,
              icon: const Icon(Icons.vertical_align_center),
              label: Text(lang == 'ur' ? 'درمیان' : 'Middle'),
            ),
            ButtonSegment(
              value: CaptionPosition.bottom,
              icon: const Icon(Icons.vertical_align_bottom),
              label: Text(lang == 'ur' ? 'نیچے' : 'Bottom'),
            ),
          ],
          selected: {position},
          onSelectionChanged: (s) => onPositionChanged(s.first),
        ),
      ],
    );
  }
}

class CaptionSizePicker extends StatelessWidget {
  final CaptionSize size;
  final ValueChanged<CaptionSize> onSizeChanged;
  final String lang;
  final bool dark;

  const CaptionSizePicker({
    super.key,
    required this.size,
    required this.onSizeChanged,
    required this.lang,
    this.dark = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          lang == 'ur' ? 'سائز' : 'Size',
          style: TextStyle(
            color: dark ? Colors.white : Colors.black87,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        SegmentedButton<CaptionSize>(
          segments: const [
            ButtonSegment(value: CaptionSize.small, label: Text('Small')),
            ButtonSegment(value: CaptionSize.medium, label: Text('Medium')),
            ButtonSegment(value: CaptionSize.large, label: Text('Large')),
          ],
          selected: {size},
          onSelectionChanged: (s) => onSizeChanged(s.first),
        ),
      ],
    );
  }
}

class CaptionColourPicker extends StatelessWidget {
  final int highlightColor;
  final ValueChanged<int> onHighlightChanged;
  final String lang;
  final bool dark;

  const CaptionColourPicker({
    super.key,
    required this.highlightColor,
    required this.onHighlightChanged,
    required this.lang,
    this.dark = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          lang == 'ur' ? 'رنگ' : 'Colour',
          style: TextStyle(
            color: dark ? Colors.white : Colors.black87,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 52,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: CaptionStyles.highlightChoices.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, i) {
              final c = CaptionStyles.highlightChoices[i];
              final selected = highlightColor == c;
              return GestureDetector(
                onTap: () => onHighlightChanged(c),
                child: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: Color(c),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected
                          ? (dark ? Colors.white : Colors.black87)
                          : Colors.white30,
                      width: selected ? 4 : 1,
                    ),
                  ),
                  child: selected
                      ? Icon(
                          Icons.check,
                          color:
                              c == CaptionStyles.white ||
                                  c == CaptionStyles.yellow ||
                                  c == CaptionStyles.gold
                              ? Colors.black
                              : Colors.white,
                        )
                      : null,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Animation as a separate CapCut-like choice, independent of style.
class CaptionAnimationPicker extends StatelessWidget {
  final CaptionAnimation animation;
  final ValueChanged<CaptionAnimation> onAnimationChanged;
  final String lang;
  final bool dark;

  const CaptionAnimationPicker({
    super.key,
    required this.animation,
    required this.onAnimationChanged,
    required this.lang,
    this.dark = false,
  });

  @override
  Widget build(BuildContext context) {
    final options = <(CaptionAnimation, IconData, String, String)>[
      (CaptionAnimation.karaoke, Icons.graphic_eq, 'Karaoke', 'کیروکی'),
      (CaptionAnimation.pop, Icons.bubble_chart, 'Pop', 'پاپ'),
      (CaptionAnimation.typewriter, Icons.keyboard, 'Typewriter', 'ٹائپ رائٹر'),
      (CaptionAnimation.flash, Icons.flash_on, 'Flash', 'فلیش'),
      (CaptionAnimation.bounce, Icons.sports_baseball, 'Bounce', 'باؤنس'),
      (CaptionAnimation.slideUp, Icons.arrow_upward, 'Slide Up', 'سلائیڈ اپ'),
      (CaptionAnimation.glow, Icons.auto_awesome, 'Glow', 'گلو'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          lang == 'ur' ? 'اینیمیشن' : 'Animation',
          style: TextStyle(
            color: dark ? Colors.white : Colors.black87,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 76,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: options.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final option = options[i];
              final selected = animation == option.$1;
              return GestureDetector(
                onTap: () => onAnimationChanged(option.$1),
                child: Container(
                  width: 88,
                  decoration: BoxDecoration(
                    color: selected
                        ? Colors.red
                        : (dark ? Colors.white12 : Colors.grey.shade200),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: selected
                          ? Colors.red
                          : (dark ? Colors.white24 : Colors.grey.shade300),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        option.$2,
                        color: selected
                            ? Colors.white
                            : (dark ? Colors.white70 : Colors.black87),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        lang == 'ur' ? option.$4 : option.$3,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected
                              ? Colors.white
                              : (dark ? Colors.white70 : Colors.black87),
                          fontWeight: selected
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class CaptionFxControls extends StatelessWidget {
  final String lang;
  final bool dark;
  final bool outline;
  final ValueChanged<bool>? onOutlineChanged;
  final bool shadow;
  final ValueChanged<bool>? onShadowChanged;
  final bool background;
  final ValueChanged<bool>? onBackgroundChanged;
  final bool dualLanguage;
  final ValueChanged<bool>? onDualChanged;

  const CaptionFxControls({
    super.key,
    required this.lang,
    this.dark = false,
    this.outline = true,
    this.onOutlineChanged,
    this.shadow = false,
    this.onShadowChanged,
    this.background = false,
    this.onBackgroundChanged,
    this.dualLanguage = false,
    this.onDualChanged,
  });

  Widget _chip(String label, bool on, ValueChanged<bool>? onChanged) {
    return GestureDetector(
      onTap: onChanged == null ? null : () => onChanged(!on),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: on
              ? Colors.red
              : (dark ? Colors.white12 : Colors.grey.shade200),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: on
                ? Colors.red
                : (dark ? Colors.white24 : Colors.grey.shade300),
          ),
        ),
        child: Text(
          '$label ${on ? 'ON' : 'OFF'}',
          style: TextStyle(
            color: on ? Colors.white : (dark ? Colors.white : Colors.black87),
            fontWeight: on ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'FX',
          style: TextStyle(
            color: dark ? Colors.white : Colors.black87,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (onOutlineChanged != null)
              _chip(
                lang == 'ur' ? 'آؤٹ لائن' : 'Outline',
                outline,
                onOutlineChanged,
              ),
            if (onShadowChanged != null)
              _chip(lang == 'ur' ? 'سایہ' : 'Shadow', shadow, onShadowChanged),
            if (onBackgroundChanged != null)
              _chip(
                lang == 'ur' ? 'بیک گراؤنڈ' : 'Background',
                background,
                onBackgroundChanged,
              ),
            if (onDualChanged != null)
              _chip(
                lang == 'ur' ? 'دو زبانیں' : 'Dual UR + EN',
                dualLanguage,
                onDualChanged,
              ),
          ],
        ),
      ],
    );
  }
}

/// Backwards-compatible all-controls wrapper. The caption screens
/// now show these as separate bottom-tool panels instead.
class CaptionStyleControls extends StatelessWidget {
  final CaptionPosition position;
  final ValueChanged<CaptionPosition> onPositionChanged;
  final CaptionSize size;
  final ValueChanged<CaptionSize> onSizeChanged;
  final int highlightColor;
  final ValueChanged<int> onHighlightChanged;
  final String lang;
  final CaptionFont font;
  final ValueChanged<CaptionFont> onFontChanged;
  final bool dark;
  final bool proUnlocked;
  final bool outline;
  final ValueChanged<bool>? onOutlineChanged;
  final bool shadow;
  final ValueChanged<bool>? onShadowChanged;
  final bool background;
  final ValueChanged<bool>? onBackgroundChanged;
  final bool dualLanguage;
  final ValueChanged<bool>? onDualChanged;

  const CaptionStyleControls({
    super.key,
    required this.position,
    required this.onPositionChanged,
    required this.size,
    required this.onSizeChanged,
    required this.highlightColor,
    required this.onHighlightChanged,
    required this.lang,
    required this.font,
    required this.onFontChanged,
    this.dark = false,
    this.proUnlocked = false,
    this.outline = true,
    this.onOutlineChanged,
    this.shadow = false,
    this.onShadowChanged,
    this.background = false,
    this.onBackgroundChanged,
    this.dualLanguage = false,
    this.onDualChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CaptionFontPicker(
          font: font,
          onFontChanged: onFontChanged,
          lang: lang,
          dark: dark,
          proUnlocked: proUnlocked,
        ),
        const SizedBox(height: 12),
        CaptionPositionPicker(
          position: position,
          onPositionChanged: onPositionChanged,
          lang: lang,
          dark: dark,
        ),
        const SizedBox(height: 12),
        CaptionSizePicker(
          size: size,
          onSizeChanged: onSizeChanged,
          lang: lang,
          dark: dark,
        ),
        const SizedBox(height: 12),
        CaptionColourPicker(
          highlightColor: highlightColor,
          onHighlightChanged: onHighlightChanged,
          lang: lang,
          dark: dark,
        ),
        const SizedBox(height: 12),
        CaptionFxControls(
          lang: lang,
          dark: dark,
          outline: outline,
          onOutlineChanged: onOutlineChanged,
          shadow: shadow,
          onShadowChanged: onShadowChanged,
          background: background,
          onBackgroundChanged: onBackgroundChanged,
          dualLanguage: dualLanguage,
          onDualChanged: onDualChanged,
        ),
      ],
    );
  }
}

class _StyleCard extends StatefulWidget {
  final CaptionStyle style;
  final String lang;
  final bool isSelected;
  final bool dark;
  final bool proUnlocked;
  final VoidCallback onTap;

  const _StyleCard({
    required this.style,
    required this.lang,
    required this.isSelected,
    required this.dark,
    required this.proUnlocked,
    required this.onTap,
  });

  @override
  State<_StyleCard> createState() => _StyleCardState();
}

class _StyleCardState extends State<_StyleCard> {
  Timer? _timer;
  double _pos = 0;

  // Sample line + fake 3-second loop so the motion is visible.
  static const _sampleEn = 'This is how your captions will look';
  static const _sampleUr = 'یہ آپ کے کیپشنز ہیں';

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 150), (_) {
      if (!mounted) return;
      setState(() {
        _pos += 0.15;
        if (_pos >= 3.0) _pos = 0;
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    final sample = widget.lang == 'ur' ? _sampleUr : _sampleEn;
    return GestureDetector(
      onTap: widget.onTap,
      child: Container(
        width: 168,
        decoration: BoxDecoration(
          color: widget.dark ? const Color(0xFF1E1E1E) : null,
          border: Border.all(
            color: widget.isSelected
                ? (widget.dark
                      ? Colors.red
                      : Theme.of(context).colorScheme.primary)
                : (widget.dark ? Colors.white24 : Colors.grey.shade300),
            width: widget.isSelected ? 2.5 : 1,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(11),
                  ),
                ),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Stack(
                  children: [
                    Center(
                      child: StyledCaptionText(
                        text: sample,
                        start: 0,
                        end: 3,
                        positionSeconds: _pos,
                        style: style,
                        size: CaptionSize.small,
                        highlightColor: style.highlightColor,
                        lang: widget.lang,
                      ),
                    ),
                    if (style.requiresPro)
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.amber,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            widget.proUnlocked ? 'PRO' : 'PRO 50',
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                widget.lang == 'ur' ? style.nameUr : style.nameEn,
                style: TextStyle(
                  fontWeight: widget.isSelected
                      ? FontWeight.bold
                      : FontWeight.normal,
                  fontSize: 12,
                  color: widget.dark ? Colors.white : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
