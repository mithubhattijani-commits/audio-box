import 'package:flutter/material.dart';

import '../services/caption_service.dart';
import '../services/caption_styles.dart';
import '../services/video_export_service.dart';
import 'caption_style_picker.dart';

/// Shared Caption Studio editor widgets (v1.0.10, mockup v3) — used
/// identically by the Video Caption Maker and the AI Caption
/// Generator so the two screens never drift apart again.

/// Dark style panel: presets + style cards + controls.
class CaptionStylePanel extends StatelessWidget {
  final String lang;
  final CaptionStyle style;
  final ValueChanged<CaptionStyle> onStyleSelected;
  final String presetId;
  final ValueChanged<CaptionPreset> onPresetSelected;
  final CaptionPosition position;
  final ValueChanged<CaptionPosition> onPositionChanged;
  final CaptionSize size;
  final ValueChanged<CaptionSize> onSizeChanged;
  final int highlight;
  final ValueChanged<int> onHighlightChanged;
  final CaptionFont font;
  final ValueChanged<CaptionFont> onFontChanged;
  final bool fxOutline;
  final ValueChanged<bool> onOutlineChanged;
  final bool fxShadow;
  final ValueChanged<bool> onShadowChanged;
  final bool fxBackground;
  final ValueChanged<bool> onBackgroundChanged;
  final bool dualLanguage;
  final ValueChanged<bool> onDualChanged;
  final bool proUnlocked;
  final CaptionAnimation animation;
  final ValueChanged<CaptionAnimation> onAnimationChanged;

  const CaptionStylePanel({
    super.key,
    required this.lang,
    required this.style,
    required this.onStyleSelected,
    required this.presetId,
    required this.onPresetSelected,
    required this.position,
    required this.onPositionChanged,
    required this.size,
    required this.onSizeChanged,
    required this.highlight,
    required this.onHighlightChanged,
    required this.font,
    required this.onFontChanged,
    required this.fxOutline,
    required this.onOutlineChanged,
    required this.fxShadow,
    required this.onShadowChanged,
    required this.fxBackground,
    required this.onBackgroundChanged,
    required this.dualLanguage,
    required this.onDualChanged,
    this.proUnlocked = false,
    this.animation = CaptionAnimation.karaoke,
    required this.onAnimationChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CaptionPresetPicker(
            selectedPresetId: presetId,
            onPresetSelected: onPresetSelected,
            lang: lang,
            dark: false,
            proUnlocked: proUnlocked,
          ),
          const SizedBox(height: 12),
          CaptionStylePicker(
            selected: style,
            lang: lang,
            onStyleSelected: onStyleSelected,
            dark: false,
            proUnlocked: proUnlocked,
          ),
          const SizedBox(height: 12),
          CaptionAnimationPicker(
            animation: animation,
            onAnimationChanged: onAnimationChanged,
            lang: lang,
            dark: false,
          ),
          const SizedBox(height: 12),
          CaptionStyleControls(
            position: position,
            onPositionChanged: onPositionChanged,
            size: size,
            onSizeChanged: onSizeChanged,
            highlightColor: highlight,
            onHighlightChanged: onHighlightChanged,
            lang: lang,
            font: font,
            onFontChanged: onFontChanged,
            dark: false,
            proUnlocked: proUnlocked,
            outline: fxOutline,
            onOutlineChanged: onOutlineChanged,
            shadow: fxShadow,
            onShadowChanged: onShadowChanged,
            background: fxBackground,
            onBackgroundChanged: onBackgroundChanged,
            dualLanguage: dualLanguage,
            onDualChanged: onDualChanged,
          ),
        ],
      ),
    );
  }
}

class CaptionTimelineStrip extends StatelessWidget {
  final List<CaptionSegment> segments;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  const CaptionTimelineStrip({
    super.key,
    required this.segments,
    required this.selectedIndex,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'TIMELINE',
            style: TextStyle(
              color: Color(0xFF4B5563),
              fontWeight: FontWeight.bold,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: segments.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final selected = i == selectedIndex;
                return GestureDetector(
                  onTap: () => onSelect(i),
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: selected ? Colors.green : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: selected
                            ? Colors.green
                            : const Color(0xFFE5E7EB),
                      ),
                    ),
                    child: Text(
                      segments[i].timeLabel,
                      style: TextStyle(
                        color: selected
                            ? Colors.white
                            : const Color(0xFF4B5563),
                        fontWeight: selected
                            ? FontWeight.bold
                            : FontWeight.normal,
                        fontSize: 12,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Easy inline caption-text editor for the Edit bottom tool.
/// The parent keys this widget by segment identity so switching
/// lines loads that line's text/timing without stale controllers.
class CaptionTextEditorPanel extends StatefulWidget {
  final CaptionSegment segment;
  final String lang;
  final ValueChanged<EditedCaptionLine> onSave;
  final ValueChanged<double> onNudge;
  final VoidCallback onDelete;

  const CaptionTextEditorPanel({
    super.key,
    required this.segment,
    required this.lang,
    required this.onSave,
    required this.onNudge,
    required this.onDelete,
  });

  @override
  State<CaptionTextEditorPanel> createState() => _CaptionTextEditorPanelState();
}

class _CaptionTextEditorPanelState extends State<CaptionTextEditorPanel> {
  late final TextEditingController _text;
  late final TextEditingController _translation;
  late final TextEditingController _start;
  late final TextEditingController _end;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: widget.segment.text);
    _translation = TextEditingController(text: widget.segment.translation);
    _start = TextEditingController(
      text: widget.segment.start.toStringAsFixed(2),
    );
    _end = TextEditingController(text: widget.segment.end.toStringAsFixed(2));
  }

  @override
  void dispose() {
    _text.dispose();
    _translation.dispose();
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  InputDecoration _decoration(String label) => InputDecoration(
    labelText: label,
    labelStyle: const TextStyle(color: Color(0xFF4B5563)),
    enabledBorder: const OutlineInputBorder(
      borderSide: BorderSide(color: Color(0xFFE5E7EB)),
    ),
    focusedBorder: const OutlineInputBorder(
      borderSide: BorderSide(color: Colors.red),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final isUr = widget.lang == 'ur';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _text,
            maxLines: 2,
            style: const TextStyle(color: Color(0xFF111111), fontSize: 17),
            decoration: _decoration(
              isUr ? 'کیپشن ٹیکسٹ بدلیں' : 'Edit caption text',
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _translation,
                  maxLines: 1,
                  style: const TextStyle(color: Color(0xFF111111)),
                  decoration: _decoration(isUr ? 'دوسری لائن' : 'Second line'),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 82,
                child: TextField(
                  controller: _start,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: const TextStyle(color: Color(0xFF111111)),
                  decoration: _decoration('Start'),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 82,
                child: TextField(
                  controller: _end,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: const TextStyle(color: Color(0xFF111111)),
                  decoration: _decoration('End'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton(
                onPressed: () => widget.onNudge(-0.1),
                child: const Text('−0.1s'),
              ),
              OutlinedButton(
                onPressed: () => widget.onNudge(0.1),
                child: const Text('+0.1s'),
              ),
              IconButton(
                onPressed: widget.onDelete,
                icon: const Icon(Icons.delete, color: Colors.red),
                tooltip: 'Delete line',
              ),
              FilledButton.icon(
                onPressed: () => widget.onSave(
                  EditedCaptionLine(
                    text: _text.text.trim(),
                    translation: _translation.text.trim(),
                    start: double.tryParse(_start.text.trim()),
                    end: double.tryParse(_end.text.trim()),
                  ),
                ),
                icon: const Icon(Icons.check),
                label: Text(isUr ? 'محفوظ کریں' : 'Save text'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Export-sheet format choices (mockup v3-export).
enum CaptionExportFormat { srt, ass, vtt, txt, video, copy }

/// What the user picked in the export sheet.
class CaptionExportChoice {
  const CaptionExportChoice({
    required this.format,
    required this.quality,
    required this.dualLanguage,
  });

  final CaptionExportFormat format;
  final VideoExportQuality quality;
  final bool dualLanguage;
}

/// Result of the edit-line / add-line dialog.
class EditedCaptionLine {
  const EditedCaptionLine({
    required this.text,
    required this.translation,
    required this.start,
    required this.end,
  });

  final String text;
  final String translation;
  final double? start;
  final double? end;
}
