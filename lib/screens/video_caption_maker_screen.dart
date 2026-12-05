import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../l10n/strings.dart';
import '../services/ads_service.dart';
import '../services/audio_download_service.dart';
import '../services/caption_draft_service.dart';
import '../services/caption_service.dart';
import '../services/caption_history_service.dart';
import '../services/caption_styles.dart';
import '../services/on_device_transcription_service.dart';
import '../services/font_registry.dart';
import '../services/coins_service.dart';
import '../services/remote_config_service.dart';
import '../services/translation_service.dart';
import '../services/video_export_service.dart';
import '../widgets/bottom_tool_row.dart';
import '../widgets/caption_editor_widgets.dart';
import '../widgets/caption_style_picker.dart';
import '../widgets/help_whatsapp_button.dart';
import '../widgets/styled_caption_text.dart';
import 'caption_translator_screen.dart';
import 'captions_history_screen.dart';

/// Video Caption Maker (AI) (v1.0.3 batch 2, styles in v1.0.6,
/// Caption Studio redesign v1.0.10): pick a video file, transcribe
/// its audio via the proxy's POST /transcribe, then style the
/// captions — 11 CapCut-style looks (Nigraan Karaoke, Bold Pop,
/// Pop Up, Karaoke Fill, Highlight Box, Typewriter, One Word,
/// Classic, News Ticker, Spotlight, Minimal), English + Urdu, with
/// position / size / highlight-colour / font controls. The player
/// preview plays the video with the styled caption overlaid, synced
/// to playback. Caption lines can be edited (fix misheard words),
/// split, merged, re-timed, shifted, or deleted. Exports: SRT, ASS,
/// VTT, TXT, plain-text copy, and the video itself with captions
/// burned in (on-device ffmpeg, 720p/1080p).
///
/// COINS + SRT/ASS/VTT/TXT AD GATE: exactly the same as the AI
/// Caption Generator — 100 coins for one video on either engine,
/// plus 50 once per project for a Pro font/style/preset. Pro chosen
/// before generation is included in the same charge and refunded
/// with it on failure. The caption-file save goes through
/// AudioDownloadService.downloadBytesWithAds with the remote-config
/// downloadAdsRequired count (default 2, both fully watched).
/// VIDEO EXPORT AD + COINS: ONE rewarded ad, shown BEFORE the
/// burn-in runs (ad-unlock, fail-soft — skipped = no export,
/// unavailable = the export runs anyway); that same ad covers the
/// download, no second ad for the same file. The burn-in ALSO costs
/// 10 coins per started minute of video (v1.0.15, min 10, cap 100),
/// charged after the ad unlock and refunded in full on failure or
/// cancel.
///
/// WORD TIMING: the proxy returns real Whisper word timings, so the
/// karaoke / pop / typewriter styles highlight the word actually
/// being spoken — no even-split guessing (manual lines without word
/// timings fall back to even-split).
class VideoCaptionMakerScreen extends StatefulWidget {
  final CoinsService coins;

  /// Re-open a saved job from "My Captions" (v1.0.14): the segments
  /// (and file name) are loaded instead of the auto-draft. Null =
  /// normal fresh open.
  final List<CaptionSegment>? initialSegments;
  final String? initialFileName;

  const VideoCaptionMakerScreen({
    super.key,
    required this.coins,
    this.initialSegments,
    this.initialFileName,
  });

  @override
  State<VideoCaptionMakerScreen> createState() =>
      _VideoCaptionMakerScreenState();
}

class _VideoCaptionMakerScreenState extends State<VideoCaptionMakerScreen> {
  static const String _draftKey = 'video_caption_maker';

  File? _file;
  String? _fileName;
  VideoPlayerController? _controller;
  bool _playerReady = false;
  String _lang = 'ur';
  // Transcription engine: server or on-device. Both cost exactly
  // 100 coins per file/video in v1.0.17.
  String _engine = 'server';
  double? _modelDownloadProgress;
  bool _busy = false;
  bool _exporting = false;
  // CapCut-like editor: one focused panel above the swipeable
  // bottom tool line. Media is open first.
  String? _activeTool = 'media';
  bool _proUnlocked = false;
  bool _proChargeInFlight = false;
  double _exportProgress = 0;
  String? _message;

  // v1.0.6 — caption styling (editable segment list + style choices).
  List<CaptionSegment> _segments = [];
  CaptionStyle _style = CaptionStyles.all.first;
  CaptionPosition _position = CaptionPosition.bottom;
  CaptionSize _size = CaptionSize.medium;
  int _highlight = CaptionStyles.green;
  // Default font follows the default language (Urdu = Jameel Noori).
  CaptionFont _font = CaptionFonts.jameelKasheeda;
  CaptionAnimation _animation = CaptionStyles.all.first.animation;

  // v1.0.10 — Caption Studio: FX toggles, dual captions, presets,
  // editor selection, undo/redo, draft auto-save, export quality.
  bool _fxOutline = true;
  bool _fxShadow = true;
  bool _fxBackground = false;
  bool _dualLanguage = false;
  String _presetId = CaptionPresets.nigraanNews.id;
  int _selectedIndex = -1;
  VideoExportQuality _quality = VideoExportQuality.p720;
  final List<List<CaptionSegment>> _undoStack = [];
  final List<List<CaptionSegment>> _redoStack = [];
  Timer? _draftTimer;
  bool _draftRestored = false;

  Duration? get _duration => _playerReady ? _controller?.value.duration : null;

  bool get _proSelected =>
      CaptionPricing.isProSelection(style: _style, font: _font);

  bool get _proChargePending => _proSelected && !_proUnlocked;

  int get _cost => CaptionService.generationCost(
    proSelected: _proSelected,
    proUnlocked: _proUnlocked,
  );

  bool get _isVertical {
    final controller = _controller;
    if (controller == null || !_playerReady) return false;
    return controller.value.aspectRatio < 1.0;
  }

  ({int x, int y}) get _assCanvas =>
      _isVertical ? (x: 1080, y: 1920) : (x: 1280, y: 720);

  @override
  void initState() {
    super.initState();
    final initial = widget.initialSegments;
    if (initial != null && initial.isNotEmpty) {
      // Re-opened from "My Captions": load the saved job, not the
      // auto-draft (the source file may be gone from the phone).
      _segments = List.of(initial);
      _selectedIndex = 0;
      _activeTool = 'edit';
      _fileName = widget.initialFileName;
    } else {
      _restoreDraft();
    }
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  // ---- draft auto-save / restore ----

  void _scheduleDraftSave() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 800), () {
      final file = _file;
      if (file == null || !mounted) return;
      unawaited(
        CaptionDraftService.saveDraft(
          _draftKey,
          CaptionDraftService.encodeDraft(
            filePath: file.path,
            fileName: _fileName ?? '',
            lang: _lang,
            segments: _segments,
            styleId: _style.id,
            position: _position.name,
            size: _size.name,
            highlightColor: _highlight,
            fontId: _font.id,
            outline: _fxOutline,
            shadow: _fxShadow,
            background: _fxBackground,
            dualLanguage: _dualLanguage,
            presetId: _presetId,
            selectedIndex: _selectedIndex,
            animation: _animation.name,
            proUnlocked: _proUnlocked,
          ),
        ),
      );
    });
  }

  Future<void> _restoreDraft() async {
    final draft = await CaptionDraftService.loadDraft(_draftKey);
    if (draft == null || !mounted) return;
    final path = (draft['filePath'] ?? '').toString();
    if (path.isEmpty || !await File(path).exists()) {
      await CaptionDraftService.clearDraft(_draftKey);
      return;
    }
    final file = File(path);
    final size = await file.length();
    if (size > CaptionService.maxFileBytes) {
      await CaptionDraftService.clearDraft(_draftKey);
      return;
    }
    final controller = VideoPlayerController.file(file);
    try {
      await controller.initialize();
    } catch (_) {
      await controller.dispose();
      return;
    }
    if (!mounted) {
      await controller.dispose();
      return;
    }
    if (controller.value.duration.inSeconds >
        CaptionService.maxDurationSeconds) {
      await controller.dispose();
      return;
    }
    await _controller?.dispose();
    setState(() {
      _file = file;
      _fileName = (draft['fileName'] ?? '').toString();
      _controller = controller;
      _playerReady = true;
      _lang = (draft['lang'] ?? 'ur').toString();
      _segments = CaptionDraftService.decodeSegments(draft);
      _style = CaptionStyles.byId((draft['styleId'] ?? '').toString());
      _position = CaptionPosition.values.firstWhere(
        (p) => p.name == draft['position'],
        orElse: () => _style.position,
      );
      _size = CaptionSize.values.firstWhere(
        (s) => s.name == draft['size'],
        orElse: () => CaptionSize.medium,
      );
      _highlight = (draft['highlightColor'] as num?)?.toInt() ?? _highlight;
      _font = CaptionFonts.byId((draft['fontId'] ?? '').toString());
      _fxOutline = draft['outline'] == true;
      _fxShadow = draft['shadow'] == true;
      _fxBackground = draft['background'] == true;
      _dualLanguage = draft['dualLanguage'] == true;
      _presetId = (draft['presetId'] ?? '').toString();
      _selectedIndex = (draft['selectedIndex'] as num?)?.toInt() ?? -1;
      _animation = CaptionAnimation.values.firstWhere(
        (a) => a.name == draft['animation'],
        orElse: () => _style.animation,
      );
      _proUnlocked =
          draft['proUnlocked'] == true ||
          (!draft.containsKey('proUnlocked') && _proSelected);
      _draftRestored = true;
      _message = 'Draft restored — your last captions are back.';
    });
  }

  /// Apply a restored/loaded draft's settings (shared by pick + init).
  void _applyDraftSettings(Map<String, dynamic> draft) {
    _lang = (draft['lang'] ?? _lang).toString();
    _segments = CaptionDraftService.decodeSegments(draft);
    _style = CaptionStyles.byId((draft['styleId'] ?? '').toString());
    _position = CaptionPosition.values.firstWhere(
      (p) => p.name == draft['position'],
      orElse: () => _style.position,
    );
    _size = CaptionSize.values.firstWhere(
      (s) => s.name == draft['size'],
      orElse: () => CaptionSize.medium,
    );
    _highlight = (draft['highlightColor'] as num?)?.toInt() ?? _highlight;
    _font = CaptionFonts.byId((draft['fontId'] ?? '').toString());
    _fxOutline = draft['outline'] == true;
    _fxShadow = draft['shadow'] == true;
    _fxBackground = draft['background'] == true;
    _dualLanguage = draft['dualLanguage'] == true;
    _presetId = (draft['presetId'] ?? '').toString();
    _selectedIndex = (draft['selectedIndex'] as num?)?.toInt() ?? -1;
    _animation = CaptionAnimation.values.firstWhere(
      (a) => a.name == draft['animation'],
      orElse: () => _style.animation,
    );
    // Legacy drafts had no unlock field and their Pro look was free
    // then; never charge retroactively for restoring one.
    _proUnlocked =
        draft['proUnlocked'] == true ||
        (!draft.containsKey('proUnlocked') && _proSelected);
  }

  // ---- undo / redo + segment edits ----

  void _pushUndo() {
    _undoStack.add(List.of(_segments));
    if (_undoStack.length > 50) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _setSegments(List<CaptionSegment> next) {
    _pushUndo();
    setState(() => _segments = next);
    _scheduleDraftSave();
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(List.of(_segments));
    setState(() {
      _segments = _undoStack.removeLast();
      if (_selectedIndex >= _segments.length) _selectedIndex = -1;
    });
    _scheduleDraftSave();
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(List.of(_segments));
    setState(() {
      _segments = _redoStack.removeLast();
      if (_selectedIndex >= _segments.length) _selectedIndex = -1;
    });
    _scheduleDraftSave();
  }

  void _selectSegment(int index) {
    final controller = _controller;
    setState(() => _selectedIndex = index);
    if (controller != null && _playerReady) {
      controller.seekTo(
        Duration(milliseconds: (_segments[index].start * 1000).round()),
      );
    }
  }

  /// Split the selected line in two at its middle word boundary.
  void _splitSelected() {
    if (_selectedIndex < 0 || _selectedIndex >= _segments.length) {
      setState(() => _message = 'Tap a caption line first, then Split.');
      return;
    }
    final seg = _segments[_selectedIndex];
    final words = CaptionStyles.wordsOf(seg.text);
    if (words.length < 2) {
      setState(() => _message = 'That line is too short to split.');
      return;
    }
    final cut = words.length ~/ 2;
    final mid = (seg.start + seg.end) / 2;
    final firstWords = words.sublist(0, cut);
    final secondWords = words.sublist(cut);
    List<CaptionWord> splitWords(List<CaptionWord> all, bool first) {
      if (all.isEmpty) return const [];
      return all.where((w) => first ? w.end <= mid : w.start >= mid).toList();
    }

    final next = List.of(_segments);
    next[_selectedIndex] = seg.copyWith(
      end: mid,
      text: firstWords.join(' '),
      words: splitWords(seg.words, true),
    );
    next.insert(
      _selectedIndex + 1,
      seg.copyWith(
        start: mid,
        text: secondWords.join(' '),
        words: splitWords(seg.words, false),
      ),
    );
    _setSegments(next);
  }

  /// Merge the selected line with the next one.
  void _mergeSelected() {
    if (_selectedIndex < 0 || _selectedIndex >= _segments.length) {
      setState(() => _message = 'Tap a caption line first, then Merge.');
      return;
    }
    if (_selectedIndex + 1 >= _segments.length) {
      setState(() => _message = 'No next line to merge with.');
      return;
    }
    final a = _segments[_selectedIndex];
    final b = _segments[_selectedIndex + 1];
    final next = List.of(_segments);
    next[_selectedIndex] = CaptionSegment(
      start: a.start,
      end: b.end,
      text: '${a.text} ${b.text}'.trim(),
      words: [...a.words, ...b.words],
      translation: [
        a.translation,
        b.translation,
      ].where((t) => t.trim().isNotEmpty).join(' '),
    );
    next.removeAt(_selectedIndex + 1);
    _setSegments(next);
  }

  /// Shift every caption by [deltaSeconds] (negative = earlier).
  /// Clamped so no line starts before 0.
  void _shiftAll(double deltaSeconds) {
    if (_segments.isEmpty) return;
    final minStart = _segments
        .map((s) => s.start)
        .reduce((a, b) => a < b ? a : b);
    var shift = deltaSeconds;
    if (minStart + shift < 0) shift = -minStart;
    if (shift == 0) return;
    _setSegments(
      _segments
          .map(
            (s) => s.copyWith(
              start: s.start + shift,
              end: s.end + shift,
              words: s.words
                  .map(
                    (w) => CaptionWord(
                      word: w.word,
                      start: w.start + shift,
                      end: w.end + shift,
                    ),
                  )
                  .toList(),
            ),
          )
          .toList(),
    );
  }

  /// Nudge the selected line by [deltaSeconds] (±0.1s buttons).
  void _nudgeSelected(double deltaSeconds) {
    if (_selectedIndex < 0 || _selectedIndex >= _segments.length) {
      setState(() => _message = 'Tap a caption line first.');
      return;
    }
    final seg = _segments[_selectedIndex];
    var start = seg.start + deltaSeconds;
    var end = seg.end + deltaSeconds;
    if (start < 0) {
      end -= start;
      start = 0;
    }
    if (end <= start + 0.2) end = start + 0.2;
    final shift = start - seg.start;
    final next = List.of(_segments);
    next[_selectedIndex] = seg.copyWith(
      start: start,
      end: end,
      words: seg.words
          .map(
            (w) => CaptionWord(
              word: w.word,
              start: w.start + shift,
              end: w.end + shift,
            ),
          )
          .toList(),
    );
    _setSegments(next);
  }

  /// Pro gate (v1.0.17): 50 coins once per project.
  ///
  /// Before captions exist, Pro is only preselected: the 50 is
  /// included in the single generation charge (150 total) and
  /// refunded with it if generation fails. Once captions already
  /// exist (generated/imported/manual/history), choosing Pro asks
  /// first, charges once, and later Pro changes are free.
  /// [_proChargeInFlight] is set synchronously before spending so a
  /// double tap cannot charge twice.
  Future<bool> _ensureProSelection(
    bool pro, {
    bool forceImmediate = false,
  }) async {
    if (!pro || _proUnlocked) return true;
    if (_segments.isEmpty && !forceImmediate) return true;
    if (_proChargeInFlight || _busy) return false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Pro style / font'),
        content: const Text(
          'Pro style/font is 50 extra coins once for this video. '
          'After that, other Pro styles/fonts on this video are free.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Use Pro — 50 coins'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _proUnlocked) {
      return _proUnlocked;
    }
    if (_proChargeInFlight) return false;
    _proChargeInFlight = true;
    try {
      final spent = await widget.coins.spend(
        CaptionPricing.proStyleCoins,
        reason: 'caption_pro_style',
      );
      if (!mounted) return spent;
      setState(() {
        if (spent) {
          _proUnlocked = true;
          _message = 'Pro unlocked for this video.';
        } else {
          _message = 'Not enough coins — Pro style/font costs 50 coins.';
        }
      });
      if (spent) _scheduleDraftSave();
      return spent;
    } finally {
      _proChargeInFlight = false;
    }
  }

  Future<void> _selectStyle(CaptionStyle style) async {
    if (_busy || _proChargeInFlight) return;
    final nextFont = style.fontId.isNotEmpty
        ? CaptionFonts.byId(style.fontId)
        : _font;
    final pro = style.requiresPro || nextFont.isPro;
    if (!await _ensureProSelection(pro) || !mounted) return;
    setState(() {
      _style = style;
      _position = style.position;
      _highlight = style.highlightColor;
      _animation = style.animation;
      _presetId = '';
      _font = nextFont;
    });
    unawaited(FontRegistry.ensureLoaded(nextFont));
    _scheduleDraftSave();
  }

  Future<void> _selectFont(CaptionFont font) async {
    if (_busy || _proChargeInFlight) return;
    final pro = _style.requiresPro || font.isPro;
    if (!await _ensureProSelection(pro) || !mounted) return;
    setState(() {
      _font = font;
      _presetId = '';
    });
    unawaited(FontRegistry.ensureLoaded(font));
    _scheduleDraftSave();
  }

  Future<void> _applyPreset(CaptionPreset preset) async {
    if (_busy || _proChargeInFlight) return;
    final style = CaptionStyles.byId(preset.styleId);
    final offered = CaptionFonts.forLang(_lang);
    final nextFont = offered.any((f) => f.id == preset.fontId)
        ? CaptionFonts.byId(preset.fontId)
        : _font;
    final pro = style.requiresPro || nextFont.isPro;
    if (!await _ensureProSelection(pro) || !mounted) return;
    setState(() {
      _presetId = preset.id;
      _style = style;
      _position = preset.position;
      _size = preset.size;
      _highlight = preset.highlightColor;
      _animation = style.animation;
      _fxOutline = preset.outline;
      _fxShadow = preset.shadow;
      _fxBackground = preset.background;
      _font = nextFont;
    });
    unawaited(FontRegistry.ensureLoaded(nextFont));
    _scheduleDraftSave();
  }

  Future<void> _pickVideo() async {
    if (_busy) return;
    // file_picker 13.x API: FilePicker.pickFile() returns a single
    // PlatformFile (null on cancel); the old FilePicker.platform
    // + FilePickerResult API is gone in 13.x.
    final picked = await FilePicker.pickFile(type: FileType.video);
    if (picked == null) return;
    final path = picked.path;
    if (path == null) {
      if (mounted) {
        setState(() => _message = 'Could not read that video.');
      }
      return;
    }
    final file = File(path);
    final size = await file.length();
    if (size > CaptionService.maxFileBytes) {
      if (!mounted) return;
      setState(() {
        _message = 'Video is too large — max 25 MB.';
        _segments = [];
      });
      return;
    }
    await _controller?.dispose();
    final controller = VideoPlayerController.file(file);
    setState(() {
      _file = file;
      _fileName = picked.name;
      _controller = controller;
      _playerReady = false;
      _segments = [];
      _proUnlocked = false;
      _selectedIndex = -1;
      _undoStack.clear();
      _redoStack.clear();
      _message = null;
    });
    try {
      await controller.initialize();
      if (!mounted) return;
      if (controller.value.duration.inSeconds >
          CaptionService.maxDurationSeconds) {
        setState(() {
          _message = 'Video is too long — max 10 minutes.';
          _file = null;
          _fileName = null;
        });
        await controller.dispose();
        if (mounted) setState(() => _controller = null);
        return;
      }
      // Same file as the saved draft? Restore the draft's captions.
      final draft = await CaptionDraftService.loadDraft(_draftKey);
      if (!mounted) return;
      setState(() {
        _playerReady = true;
        if (draft != null &&
            (draft['fileName'] ?? '') == picked.name &&
            (draft['segments'] is List) &&
            (draft['segments'] as List).isNotEmpty) {
          _applyDraftSettings(draft);
          _draftRestored = true;
          _message = 'Draft restored — your last captions are back.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Could not play that video: $e');
    }
  }

  /// Import captions from an SRT (or VTT) document — pasted text or
  /// a picked file (v1.0.14). Reuses [TranslationService.parseSrt];
  /// VTT works because its cues use the same timestamp shape (the
  /// WEBVTT header line is stripped first). Imported lines keep
  /// even-split timings (same limitation as Jaani Studio).
  Future<void> _importSrt() async {
    if (_busy) return;
    final controller = TextEditingController();
    final pasted = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Import SRT / VTT'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                maxLines: 8,
                minLines: 4,
                decoration: const InputDecoration(
                  hintText: 'Paste SRT or VTT captions here…',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () async {
                  final picked = await FilePicker.pickFile(
                    type: FileType.custom,
                    allowedExtensions: ['srt', 'vtt', 'txt'],
                  );
                  if (picked?.path != null) {
                    final text = await File(picked!.path!).readAsString();
                    if (context.mounted) {
                      Navigator.of(context).pop(text);
                    }
                  }
                },
                icon: const Icon(Icons.attach_file),
                label: const Text('Pick .srt / .vtt file'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Import'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (pasted == null || pasted.trim().isEmpty || !mounted) return;
    var text = pasted.trim();
    if (text.toUpperCase().startsWith('WEBVTT')) {
      final nl = text.indexOf('\n');
      if (nl >= 0) text = text.substring(nl + 1).trim();
    }
    try {
      final segments = TranslationService.parseSrt(text);
      if (segments.isNotEmpty &&
          !await _ensureProSelection(_proSelected, forceImmediate: true)) {
        return;
      }
      if (!mounted) return;
      setState(() {
        _segments = segments;
        _selectedIndex = segments.isEmpty ? -1 : 0;
        _undoStack.clear();
        _redoStack.clear();
        _activeTool = 'edit';
        _message = 'Imported ${segments.length} caption lines.';
      });
      _scheduleDraftSave();
    } catch (e) {
      if (mounted) setState(() => _message = 'Import failed: $e');
    }
  }

  Future<void> _transcribe() async {
    final file = _file;
    if (file == null || _busy) return;
    final locale = Localizations.localeOf(context);
    if (!widget.coins.canAfford(_cost)) {
      setState(
        () => _message = AppStrings.tr('not_enough_coins_captions', locale),
      );
      return;
    }
    final proExtra = _proChargePending ? CaptionPricing.proStyleCoins : 0;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final TranscriptionResult result;
      if (_engine == 'ondevice') {
        // On-device: 100 coins for this file (+50 Pro if pending),
        // charged once and refunded in full on failure.
        final segments = await OnDeviceTranscriptionService.transcribeCharged(
          coins: widget.coins,
          file: file,
          lang: _lang,
          onModelDownloadProgress: (p) {
            if (mounted) {
              setState(() => _modelDownloadProgress = p);
            }
          },
          extraCoins: proExtra,
        );
        if (mounted) setState(() => _modelDownloadProgress = null);
        result = TranscriptionResult(
          segments: segments,
          srt: CaptionService.buildSrt(segments),
          model: 'whisper-tiny-on-device',
        );
      } else {
        result = await CaptionService.transcribeCharged(
          coins: widget.coins,
          file: file,
          lang: _lang,
          duration: _duration,
          extraCoins: proExtra,
        );
      }
      if (!mounted) return;
      setState(() {
        if (proExtra > 0) _proUnlocked = true;
        _activeTool = 'edit';
        _segments = List.of(result.segments);
        _selectedIndex = _segments.isEmpty ? -1 : 0;
        _undoStack.clear();
        _redoStack.clear();
      });
      _scheduleDraftSave();
    } on InsufficientCoinsException {
      if (!mounted) return;
      setState(
        () => _message = AppStrings.tr('not_enough_coins_captions', locale),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Transcription failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyCaptions() async {
    if (_segments.isEmpty) return;
    // Copy copies PLAIN TEXT (not SRT) — paste it anywhere.
    await Clipboard.setData(
      ClipboardData(
        text: CaptionService.buildPlainText(
          _segments,
          dualLanguage: _dualLanguage,
        ),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Captions copied as plain text.')),
    );
  }

  String _baseName() {
    final name = _fileName ?? 'captions';
    return name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
  }

  String _assContent() {
    final canvas = _assCanvas;
    return CaptionService.buildAss(
      _segments,
      _style,
      position: _position,
      size: _size,
      highlightColor: _highlight,
      fontFamily: _font.family,
      playResX: canvas.x,
      playResY: canvas.y,
      outline: _fxOutline,
      shadow: _fxShadow,
      background: _fxBackground,
      dualLanguage: _dualLanguage,
      animationOverride: _animation,
    );
  }

  Future<void> _saveSrt() async {
    if (_segments.isEmpty) return;
    await AudioDownloadService.downloadBytesWithAds(
      context,
      adsRequired: RemoteConfigService.instance.config.downloadAdsRequired,
      fileName: '${_baseName()}.srt',
      bytes: utf8.encode(CaptionService.buildSrt(_segments)),
    );
  }

  Future<void> _saveAss() async {
    if (_segments.isEmpty) return;
    await AudioDownloadService.downloadBytesWithAds(
      context,
      adsRequired: RemoteConfigService.instance.config.downloadAdsRequired,
      fileName: '${_baseName()}.ass',
      bytes: utf8.encode(_assContent()),
    );
  }

  Future<void> _saveVtt() async {
    if (_segments.isEmpty) return;
    await AudioDownloadService.downloadBytesWithAds(
      context,
      adsRequired: RemoteConfigService.instance.config.downloadAdsRequired,
      fileName: '${_baseName()}.vtt',
      bytes: utf8.encode(
        CaptionService.buildVtt(_segments, dualLanguage: _dualLanguage),
      ),
    );
  }

  Future<void> _saveTxt() async {
    if (_segments.isEmpty) return;
    await AudioDownloadService.downloadBytesWithAds(
      context,
      adsRequired: RemoteConfigService.instance.config.downloadAdsRequired,
      fileName: '${_baseName()}.txt',
      bytes: utf8.encode(
        CaptionService.buildTxt(_segments, dualLanguage: _dualLanguage),
      ),
    );
  }

  /// Video export: ONE rewarded ad BEFORE the burn-in (ad-unlock).
  /// Skipped ad = no export + a short message. No ad available =
  /// fail-soft, the export runs anyway. The same ad covers the
  /// download — no second ad is shown for this file.
  /// COINS (v1.0.15): the burn-in also costs 10 coins per started
  /// minute of video (min 10, cap 100) — charged after the ad unlock
  /// and refunded in full when the export fails or is cancelled.
  Future<void> _exportVideo() async {
    final file = _file;
    if (file == null || _segments.isEmpty || _exporting) return;
    final locale = Localizations.localeOf(context);
    setState(() {
      _exporting = true;
      _exportProgress = 0;
      _message = null;
    });
    final unlock = await VideoExportService.requestUnlock();
    if (!mounted) return;
    if (unlock == VideoExportUnlock.denied) {
      setState(() {
        _exporting = false;
        _message = 'Watch the full ad to export the video.';
      });
      return;
    }
    final burnInCost = VideoExportService.costForDuration(_duration);
    if (!widget.coins.canAfford(burnInCost)) {
      setState(() {
        _exporting = false;
        _message = AppStrings.tr('not_enough_coins', locale);
      });
      return;
    }
    final spent = await widget.coins.spend(
      burnInCost,
      reason: 'caption_burn_in',
    );
    if (!mounted) return;
    if (!spent) {
      setState(() {
        _exporting = false;
        _message = AppStrings.tr('not_enough_coins', locale);
      });
      return;
    }
    final result = await VideoExportService.exportVideo(
      inputVideo: file,
      assContent: _assContent(),
      quality: _quality,
      baseName: _baseName(),
      onProgress: (progress) {
        if (mounted) setState(() => _exportProgress = progress);
      },
    );
    if (!mounted) return;
    if (!result.success) {
      // Failed or cancelled after the charge: refund in full.
      await widget.coins.add(burnInCost, reason: 'caption_burn_in_refund');
      if (!mounted) return;
    }
    setState(() {
      _exporting = false;
      _exportProgress = 0;
      _message = result.success
          ? 'Video saved to ${result.outputPath}'
          : result.cancelled
          ? 'Video export cancelled — partial file deleted.'
          : 'Video export failed: ${result.error}';
    });
  }

  void _saveEditedLine(int index, EditedCaptionLine edited) {
    if (index < 0 || index >= _segments.length) return;
    if (edited.text.isEmpty) {
      setState(() => _message = 'Caption text cannot be empty.');
      return;
    }
    final seg = _segments[index];
    final start = edited.start;
    final end = edited.end;
    if (start != null && end != null && end <= start) {
      setState(() => _message = 'End time must be after start time.');
      return;
    }
    final next = List.of(_segments);
    final textChanged = edited.text != seg.text;
    next[index] = seg.copyWith(
      text: edited.text,
      translation: edited.translation,
      start: start ?? seg.start,
      end: end ?? seg.end,
      words: textChanged ? const [] : seg.words,
    );
    _setSegments(next);
    setState(() {
      _selectedIndex = index;
      _message = 'Caption text saved.';
    });
  }

  void _deleteSegment(int index) {
    if (index < 0 || index >= _segments.length) return;
    _pushUndo();
    setState(() {
      _segments.removeAt(index);
      if (_segments.isEmpty) {
        _selectedIndex = -1;
      } else if (_selectedIndex >= _segments.length) {
        _selectedIndex = _segments.length - 1;
      }
    });
    _scheduleDraftSave();
  }

  /// Manual line: type the text + set start/end time, no AI.
  Future<void> _addManualLine() async {
    if (!await _ensureProSelection(_proSelected, forceImmediate: true)) {
      return;
    }
    if (!mounted) return;
    final duration = _duration;
    final textController = TextEditingController();
    final startController = TextEditingController(
      text: _segments.isEmpty ? '0' : _segments.last.end.toStringAsFixed(2),
    );
    final endController = TextEditingController(
      text: _segments.isEmpty
          ? '2'
          : (_segments.last.end + 2).toStringAsFixed(2),
    );
    final added = await showDialog<EditedCaptionLine>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add caption line'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: textController,
                autofocus: true,
                maxLines: 3,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: 'Caption text (emoji allowed 🙂)',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: startController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: 'Start (s)',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: endController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: 'End (s)',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(
              EditedCaptionLine(
                text: textController.text.trim(),
                translation: '',
                start: double.tryParse(startController.text.trim()),
                end: double.tryParse(endController.text.trim()),
              ),
            ),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    textController.dispose();
    startController.dispose();
    endController.dispose();
    if (added == null || added.text.isEmpty || !mounted) return;
    final start = added.start ?? 0;
    final end = added.end ?? (start + 2);
    if (end <= start) {
      setState(() => _message = 'End time must be after start time.');
      return;
    }
    if (duration != null && start > duration.inSeconds) {
      setState(() => _message = 'Start time is past the video length.');
      return;
    }
    final next = List.of(_segments)
      ..add(CaptionSegment(start: start, end: end, text: added.text))
      ..sort((a, b) => a.start.compareTo(b.start));
    _setSegments(next);
    setState(
      () => _selectedIndex = next.indexWhere(
        (s) => s.text == added.text && s.start == start,
      ),
    );
  }

  /// The caption line whose time range contains [position], if any.
  CaptionSegment? _currentCaption(Duration position) {
    if (_segments.isEmpty) return null;
    final pos = position.inMilliseconds / 1000;
    for (final seg in _segments) {
      if (pos >= seg.start && pos < seg.end) return seg;
    }
    return null;
  }

  String _clockLabel(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Alignment _positionAlign() => switch (_position) {
    CaptionPosition.top => Alignment.topCenter,
    CaptionPosition.middle => Alignment.center,
    CaptionPosition.bottom => Alignment.bottomCenter,
  };

  // ---- Bottom tool row (v1.0.14) ----
  //
  // The editor toolbar lives in the fixed 76 px row now (Style /
  // Split / Merge / + Line / Translate / Undo / Redo) and the style
  // panel lives in the fixed slot above it (keyboard-aware height).
  // Both are the SAME widgets/callbacks as before — promoted out of
  // the scroll, not rebuilt.

  void _toggleTool(String id) {
    setState(() => _activeTool = _activeTool == id ? null : id);
  }

  String _toolTitle(String id) => switch (id) {
    'media' => 'Media & Generate',
    'edit' => 'Edit caption text',
    'style' => 'Style',
    'font' => 'Font',
    'colour' => 'Colour',
    'animation' => 'Animation',
    'preset' => 'Preset',
    'position' => 'Position',
    'size' => 'Size',
    'fx' => 'FX',
    'lines' => 'Caption lines',
    'export' => 'Export',
    _ => id,
  };

  Widget _darkPanel(Widget child) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1A),
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }

  Widget _mediaPanel(Locale locale) {
    return _darkPanel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _pickVideo,
                  icon: const Icon(Icons.attach_file, size: 18),
                  label: const Text('Pick'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _importSrt,
                  icon: const Icon(Icons.subtitles, size: 18),
                  label: const Text('Import'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _openHistory,
                  icon: const Icon(Icons.history, size: 18),
                  label: const Text('History'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _fileName == null
                ? 'Pick a video. Generate captions for 100 coins.'
                : '$_fileName\n${'Duration: ${_clockLabel(_duration ?? Duration.zero)} • Generate: $_cost coins${_isVertical ? ' • Vertical' : ''}'}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'server', label: Text('Server')),
              ButtonSegment(value: 'ondevice', label: Text('On-device')),
            ],
            selected: {_engine},
            onSelectionChanged: _busy
                ? null
                : (v) => setState(() => _engine = v.first),
          ),
          if (_engine == 'ondevice')
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'Offline Whisper model downloads once (~74 MB).',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ),
          if (_modelDownloadProgress != null) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: _modelDownloadProgress),
          ],
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: (_busy || _file == null) ? null : _transcribe,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.closed_caption),
            label: Text(
              _busy
                  ? 'Generating captions…'
                  : 'Generate captions — $_cost coins'
                        '${_proChargePending ? ' (100 + Pro 50)' : ''}',
            ),
          ),
        ],
      ),
    );
  }

  void _openHistory() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CaptionsHistoryScreen(coins: widget.coins),
      ),
    );
  }

  Widget _linesPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CaptionTimelineStrip(
          segments: _segments,
          selectedIndex: _selectedIndex,
          onSelect: _selectSegment,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text(
              '${_segments.length} lines',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton(
              onPressed: () => _shiftAll(-0.5),
              child: const Text('Shift −0.5s'),
            ),
            const SizedBox(width: 6),
            OutlinedButton(
              onPressed: () => _shiftAll(0.5),
              child: const Text('Shift +0.5s'),
            ),
            const Spacer(),
            if (_draftRestored)
              const Text(
                'Draft saved',
                style: TextStyle(color: Colors.green, fontSize: 12),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ListView.builder(
            itemCount: _segments.length,
            itemBuilder: (context, i) {
              final selected = i == _selectedIndex;
              return Card(
                color: selected ? Colors.red.shade900 : Colors.white10,
                child: ListTile(
                  dense: true,
                  onTap: () => _selectSegment(i),
                  leading: Chip(
                    label: Text(
                      _segments[i].timeLabel,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  title: Text(
                    _segments[i].text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white),
                  ),
                  subtitle: _segments[i].translation.trim().isEmpty
                      ? null
                      : Text(
                          _segments[i].translation,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70),
                        ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.edit, color: Colors.white70),
                        tooltip: 'Edit text',
                        onPressed: () {
                          _selectSegment(i);
                          setState(() => _activeTool = 'edit');
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete, color: Colors.red),
                        tooltip: 'Delete',
                        onPressed: () => _deleteSegment(i),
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

  Widget _exportPanel() {
    final adsRequired = RemoteConfigService.instance.config.downloadAdsRequired;
    Widget action(String label, IconData icon, VoidCallback onTap) {
      return OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 17),
        label: Text(label),
      );
    }

    return _darkPanel(
      SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'SRT / ASS / VTT / TXT: $adsRequired ads • '
              'Video burn-in: 1 ad + ${VideoExportService.costForDuration(_duration)} coins',
              style: const TextStyle(color: Colors.amberAccent, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                action('SRT', Icons.subtitles, _saveSrt),
                action('ASS', Icons.style, _saveAss),
                action('VTT', Icons.web, _saveVtt),
                action('TXT', Icons.text_fields, _saveTxt),
                action('Copy', Icons.copy, _copyCaptions),
                action('Share', Icons.share, _shareCaptions),
                action('Save', Icons.save_alt, _saveToHistory),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Text('Quality', style: TextStyle(color: Colors.white)),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('720p'),
                  selected: _quality == VideoExportQuality.p720,
                  onSelected: (_) =>
                      setState(() => _quality = VideoExportQuality.p720),
                ),
                const SizedBox(width: 6),
                ChoiceChip(
                  label: const Text('1080p'),
                  selected: _quality == VideoExportQuality.p1080,
                  onSelected: (_) =>
                      setState(() => _quality = VideoExportQuality.p1080),
                ),
                const Spacer(),
                FilterChip(
                  label: const Text('Dual UR+EN'),
                  selected: _dualLanguage,
                  onSelected: (v) {
                    setState(() => _dualLanguage = v);
                    _scheduleDraftSave();
                  },
                ),
              ],
            ),
            if (_file != null) ...[
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _exporting ? null : _exportVideo,
                icon: _exporting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.movie),
                label: Text(
                  _exporting
                      ? 'Exporting video…'
                      : 'Export video — captions burned in',
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.red,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
            if (_exporting) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: _exportProgress),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${(_exportProgress * 100).round()}%',
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: VideoExportService.cancel,
                    icon: const Icon(Icons.cancel),
                    label: const Text('Cancel'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _toolPanelWidget(Locale locale) {
    final tool = _activeTool;
    if (tool == null) return const SizedBox.shrink();
    final Widget content = switch (tool) {
      'media' => _mediaPanel(locale),
      'edit' =>
        _selectedIndex >= 0 && _selectedIndex < _segments.length
            ? CaptionTextEditorPanel(
                key: ValueKey(
                  'edit_${_selectedIndex}_${_segments[_selectedIndex].start}_'
                  '${_segments[_selectedIndex].end}_${_segments[_selectedIndex].text}',
                ),
                segment: _segments[_selectedIndex],
                lang: _lang,
                onSave: (edited) => _saveEditedLine(_selectedIndex, edited),
                onNudge: _nudgeSelected,
                onDelete: () => _deleteSegment(_selectedIndex),
              )
            : _darkPanel(
                const Text(
                  'Generate or add a caption line first, then tap it to edit.',
                  style: TextStyle(color: Colors.white70),
                ),
              ),
      'style' => _darkPanel(
        CaptionStylePicker(
          selected: _style,
          lang: _lang,
          dark: true,
          proUnlocked: _proUnlocked,
          onStyleSelected: (s) => unawaited(_selectStyle(s)),
        ),
      ),
      'font' => _darkPanel(
        CaptionFontPicker(
          font: _font,
          lang: _lang,
          dark: true,
          proUnlocked: _proUnlocked,
          onFontChanged: (f) => unawaited(_selectFont(f)),
        ),
      ),
      'colour' => _darkPanel(
        CaptionColourPicker(
          highlightColor: _highlight,
          lang: _lang,
          dark: true,
          onHighlightChanged: (c) {
            setState(() => _highlight = c);
            _scheduleDraftSave();
          },
        ),
      ),
      'animation' => _darkPanel(
        CaptionAnimationPicker(
          animation: _animation,
          lang: _lang,
          dark: true,
          onAnimationChanged: (a) {
            setState(() => _animation = a);
            _scheduleDraftSave();
          },
        ),
      ),
      'preset' => _darkPanel(
        CaptionPresetPicker(
          selectedPresetId: _presetId,
          lang: _lang,
          dark: true,
          proUnlocked: _proUnlocked,
          onPresetSelected: (p) => unawaited(_applyPreset(p)),
        ),
      ),
      'position' => _darkPanel(
        CaptionPositionPicker(
          position: _position,
          lang: _lang,
          dark: true,
          onPositionChanged: (p) {
            setState(() => _position = p);
            _scheduleDraftSave();
          },
        ),
      ),
      'size' => _darkPanel(
        CaptionSizePicker(
          size: _size,
          lang: _lang,
          dark: true,
          onSizeChanged: (s) {
            setState(() => _size = s);
            _scheduleDraftSave();
          },
        ),
      ),
      'fx' => _darkPanel(
        CaptionFxControls(
          lang: _lang,
          dark: true,
          outline: _fxOutline,
          onOutlineChanged: (v) {
            setState(() => _fxOutline = v);
            _scheduleDraftSave();
          },
          shadow: _fxShadow,
          onShadowChanged: (v) {
            setState(() => _fxShadow = v);
            _scheduleDraftSave();
          },
          background: _fxBackground,
          onBackgroundChanged: (v) {
            setState(() => _fxBackground = v);
            _scheduleDraftSave();
          },
          dualLanguage: _dualLanguage,
          onDualChanged: (v) {
            setState(() => _dualLanguage = v);
            _scheduleDraftSave();
          },
        ),
      ),
      'lines' => _linesPanel(),
      'export' => _exportPanel(),
      _ => const SizedBox.shrink(),
    };

    final keyboard = MediaQuery.of(context).viewInsets.bottom;
    final screenH = MediaQuery.of(context).size.height;
    final height = keyboard > 0
        ? lowerZoneHeight(context)
        : (screenH < 700 ? 238.0 : 286.0);
    return SizedBox(
      height: height,
      child: Container(
        color: const Color(0xFF111111),
        padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
        child: Column(
          children: [
            BottomToolPanelHeader(
              title: _toolTitle(tool),
              dark: true,
              onClose: () => setState(() => _activeTool = null),
            ),
            Expanded(
              child: tool == 'lines'
                  ? content
                  : SingleChildScrollView(child: content),
            ),
          ],
        ),
      ),
    );
  }

  Widget _selectedCaptionBar() {
    if (_segments.isEmpty ||
        _selectedIndex < 0 ||
        _selectedIndex >= _segments.length) {
      return const SizedBox.shrink();
    }
    final seg = _segments[_selectedIndex];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      child: Material(
        color: const Color(0xFF1A1A1A),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _activeTool = 'edit'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              children: [
                Chip(
                  label: Text(
                    seg.timeLabel,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    seg.text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                const Icon(Icons.edit, color: Colors.white70, size: 18),
                const SizedBox(width: 4),
                const Text('Edit', style: TextStyle(color: Colors.white70)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openTranslator() async {
    // Back-flow (v1.0.14): the Translator pops the
    // translated list; it lands as the dual-language
    // second line on the original segments (word
    // timings kept — see TranslationService).
    final translated = await Navigator.of(context).push<List<CaptionSegment>>(
      MaterialPageRoute(
        builder: (_) => CaptionTranslatorScreen(
          coins: widget.coins,
          segments: _segments,
          sourceLang: _lang,
          mediaDuration: _duration,
          fileName: _fileName,
        ),
      ),
    );
    if (translated == null ||
        translated.length != _segments.length ||
        !mounted) {
      return;
    }
    setState(() {
      _segments = [
        for (var i = 0; i < _segments.length; i++)
          _segments[i].copyWith(translation: translated[i].text),
      ];
      _dualLanguage = true;
    });
    _scheduleDraftSave();
  }

  Widget _captionToolRow() {
    final hasCaptions = _segments.isNotEmpty;
    final proBadge = _proChargePending ? 'PRO 50' : null;
    final items = <BottomToolItem>[
      BottomToolItem(
        icon: Icons.video_library,
        label: 'Media',
        badge: '$_cost',
        onTap: () => _toggleTool('media'),
      ),
      BottomToolItem(
        icon: Icons.edit,
        label: 'Edit Text',
        enabled: hasCaptions,
        onTap: () => _toggleTool('edit'),
      ),
      BottomToolItem(
        icon: Icons.style,
        label: 'Style',
        badge: proBadge,
        onTap: () => _toggleTool('style'),
      ),
      BottomToolItem(
        icon: Icons.font_download,
        label: 'Font',
        badge: proBadge,
        onTap: () => _toggleTool('font'),
      ),
      BottomToolItem(
        icon: Icons.palette,
        label: 'Colour',
        onTap: () => _toggleTool('colour'),
      ),
      BottomToolItem(
        icon: Icons.animation,
        label: 'Animation',
        onTap: () => _toggleTool('animation'),
      ),
      BottomToolItem(
        icon: Icons.auto_awesome,
        label: 'Preset',
        badge: proBadge,
        onTap: () => _toggleTool('preset'),
      ),
      BottomToolItem(
        icon: Icons.vertical_align_center,
        label: 'Position',
        onTap: () => _toggleTool('position'),
      ),
      BottomToolItem(
        icon: Icons.format_size,
        label: 'Size',
        onTap: () => _toggleTool('size'),
      ),
      BottomToolItem(
        icon: Icons.tune,
        label: 'FX',
        onTap: () => _toggleTool('fx'),
      ),
      BottomToolItem(
        icon: Icons.view_timeline,
        label: 'Lines',
        enabled: hasCaptions,
        onTap: () => _toggleTool('lines'),
      ),
      BottomToolItem(
        icon: Icons.call_split,
        label: 'Split',
        enabled: hasCaptions,
        onTap: _splitSelected,
      ),
      BottomToolItem(
        icon: Icons.merge_type,
        label: 'Merge',
        enabled: hasCaptions,
        onTap: _mergeSelected,
      ),
      BottomToolItem(icon: Icons.add, label: '+ Line', onTap: _addManualLine),
      BottomToolItem(
        icon: Icons.translate,
        label: 'Translate',
        enabled: hasCaptions,
        onTap: _openTranslator,
      ),
      BottomToolItem(
        icon: Icons.ios_share,
        label: 'Export',
        enabled: hasCaptions,
        onTap: () => _toggleTool('export'),
      ),
      BottomToolItem(
        icon: Icons.undo,
        label: 'Undo',
        enabled: _undoStack.isNotEmpty,
        onTap: _undo,
      ),
      BottomToolItem(
        icon: Icons.redo,
        label: 'Redo',
        enabled: _redoStack.isNotEmpty,
        onTap: _redo,
      ),
      BottomToolItem(
        icon: Icons.history,
        label: 'History',
        onTap: _openHistory,
      ),
      BottomToolItem(
        icon: Icons.chat,
        label: 'Help',
        onTap: () => HelpContact.openWhatsApp(context),
      ),
    ];
    const panelIds = [
      'media',
      'edit',
      'style',
      'font',
      'colour',
      'animation',
      'preset',
      'position',
      'size',
      'fx',
      'lines',
      null,
      null,
      null,
      null,
      'export',
      null,
      null,
      null,
      null,
    ];
    final selected = panelIds.indexOf(_activeTool);
    return BottomToolRow(
      selectedIndex: selected < 0 ? null : selected,
      items: items,
    );
  }

  Widget _previewArea() {
    final controller = _controller;
    if (controller == null || !_playerReady) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.movie, color: Colors.white54, size: 54),
                const SizedBox(height: 8),
                Text(
                  _fileName == null
                      ? 'Pick a video, then Generate captions'
                      : 'Loading video preview…',
                  style: const TextStyle(color: Colors.white70),
                ),
                if (_segments.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: StyledCaptionText(
                      text: _segments.first.text,
                      start: _segments.first.start,
                      end: _segments.first.end,
                      positionSeconds: _segments.first.start,
                      style: _style,
                      size: _size,
                      highlightColor: _highlight,
                      lang: _lang,
                      fontFamily: _font.family,
                      words: _segments.first.words,
                      outline: _fxOutline,
                      shadow: _fxShadow,
                      background: _fxBackground,
                      animationOverride: _animation,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Column(
        children: [
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.black,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Center(
                child: AspectRatio(
                  aspectRatio: controller.value.aspectRatio,
                  child: Stack(
                    children: [
                      VideoPlayer(controller),
                      ValueListenableBuilder<VideoPlayerValue>(
                        valueListenable: controller,
                        builder: (context, value, _) {
                          final caption = _currentCaption(value.position);
                          if (caption == null) {
                            return const SizedBox.shrink();
                          }
                          return Align(
                            alignment: _positionAlign(),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                12,
                                16,
                                12,
                                16,
                              ),
                              child: GestureDetector(
                                onTap: () {
                                  final index = _segments.indexOf(caption);
                                  if (index >= 0) _selectSegment(index);
                                  setState(() => _activeTool = 'edit');
                                },
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    StyledCaptionText(
                                      text: caption.text,
                                      start: caption.start,
                                      end: caption.end,
                                      positionSeconds:
                                          value.position.inMilliseconds / 1000,
                                      style: _style,
                                      size: _size,
                                      highlightColor: _highlight,
                                      lang: _lang,
                                      fontFamily: _font.family,
                                      words: caption.words,
                                      outline: _fxOutline,
                                      shadow: _fxShadow,
                                      background: _fxBackground,
                                      animationOverride: _animation,
                                    ),
                                    if (_dualLanguage &&
                                        caption.translation.trim().isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          caption.translation,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize:
                                                _style.fontSizePx *
                                                CaptionStyles.sizeScale(_size) *
                                                0.7,
                                            fontWeight: FontWeight.w600,
                                            shadows: const [
                                              Shadow(
                                                color: Colors.black,
                                                offset: Offset(1, 1),
                                                blurRadius: 2,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: controller,
            builder: (context, value, _) {
              final total = value.duration;
              final pos = value.position;
              return Row(
                children: [
                  IconButton(
                    icon: Icon(
                      value.isPlaying ? Icons.pause : Icons.play_arrow,
                    ),
                    onPressed: () {
                      if (value.isPlaying) {
                        controller.pause();
                      } else {
                        controller.play();
                      }
                    },
                  ),
                  Text(_clockLabel(pos)),
                  Expanded(
                    child: Slider(
                      value: total.inMilliseconds > 0
                          ? (pos.inMilliseconds / total.inMilliseconds).clamp(
                              0.0,
                              1.0,
                            )
                          : 0,
                      onChanged: (v) {
                        controller.seekTo(
                          Duration(
                            milliseconds: (v * total.inMilliseconds).round(),
                          ),
                        );
                      },
                    ),
                  ),
                  Text(_clockLabel(total)),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(AppStrings.tr('video_caption_maker', locale)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.red,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'AI',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Row(
              children: [
                Expanded(
                  child: ValueListenableBuilder<int>(
                    valueListenable: widget.coins.balance,
                    builder: (context, balance, _) {
                      return Text(
                        '${AppStrings.tr('balance', locale)}: $balance coins\n'
                        'Generate 100/video'
                        '${_proChargePending ? ' + Pro 50 once' : ''}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      );
                    },
                  ),
                ),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'ur', label: Text('اردو')),
                    ButtonSegment(value: 'en', label: Text('EN')),
                  ],
                  selected: {_lang},
                  onSelectionChanged: _busy
                      ? null
                      : (s) => setState(() {
                          _lang = s.first;
                          _font = CaptionFonts.forLang(_lang).first;
                        }),
                ),
              ],
            ),
          ),
          Expanded(child: _previewArea()),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
              child: Text(
                _message!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.red, fontSize: 12),
              ),
            ),
          _selectedCaptionBar(),
          if (_activeTool != null) _toolPanelWidget(locale),
        ],
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_segments.isEmpty) const UnityBannerAdWidget(zone: 'tools'),
          _captionToolRow(),
        ],
      ),
    );
  }

  /// Share the captions via the system share sheet (v1.0.14) —
  /// SRT or VTT text, same content as the file exports. Uses the
  /// share_plus 13.x API already in the app.
  Future<void> _shareCaptions() async {
    if (_segments.isEmpty) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Share captions as'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('srt'),
            child: const Text('SRT'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('vtt'),
            child: const Text('VTT'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    final text = choice == 'vtt'
        ? CaptionService.buildVtt(_segments, dualLanguage: _dualLanguage)
        : CaptionService.buildSrt(_segments);
    await SharePlus.instance.share(
      ShareParams(text: text, subject: '${_baseName()}.$choice'),
    );
  }

  /// Save this job to "My Captions" (v1.0.14) — explicit, per
  /// completed job. The auto-draft is untouched.
  Future<void> _saveToHistory() async {
    if (_segments.isEmpty) return;
    await CaptionHistoryService.saveEntry(
      fileName: _fileName ?? 'captions',
      screenKey: 'video_caption_maker',
      lang: _lang,
      styleId: _style.id,
      dualLanguage: _dualLanguage,
      segments: _segments,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Saved to My Captions.')));
  }
}
