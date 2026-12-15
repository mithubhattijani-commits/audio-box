/// Voice Enhance (v1.0.16) — the new permanent DFN3 tool.
///
/// Entry point (route/entry name: `VoiceEnhanceScreen`): the Tools
/// list card "Voice Enhance". Magic Box previously had NO audio
/// cleanup at all; this is the same DeepFilterNet 3 engine Jaani
/// Studio's Voice Enhance ships (verified 30.10 dB vs the official
/// DFN3 binary on the user's own voice note).
///
/// Pick a WAV or MP3 file, tap Enhance, and the tool:
///  1. downloads the DFN3 model pack (~8.6 MB) ONCE on first use
///     (free — like the Whisper model; never re-downloaded),
///  2. decodes the file to 48 kHz mono, runs DFN3 denoise on-device
///     (ONNX, no server), then a polish chain
///     (EQ -> compressor -> loudnorm -16 LUFS),
///  3. saves the enhanced MP3 to My Audio.
///
/// Costs 50 coins flat per use (v1.0.15 rule: ALL tools cost coins,
/// per-tool, modest — the same rate as Jaani's Voice Enhance).
/// Charged before the work and refunded in full on any failure
/// (download, enhance, or encode), exactly like the trimmer.
library;

import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../widgets/tool_dashboard_header.dart';

import '../models/audio_item.dart';
import '../services/audio_edit_service.dart';
import '../services/audio_library_service.dart';
import '../services/coins_service.dart';
import '../services/dfn3_pack.dart';
import '../services/dfn3_service.dart';
import '../widgets/audio_player_bar.dart';

/// Coins charged per Voice Enhance use (user-confirmed 2026-11-30).
const int voiceEnhanceCostCoins = 50;

class VoiceEnhanceScreen extends StatefulWidget {
  final CoinsService coins;
  final AudioLibraryService library;

  const VoiceEnhanceScreen({
    super.key,
    required this.coins,
    required this.library,
  });

  @override
  State<VoiceEnhanceScreen> createState() => _VoiceEnhanceScreenState();
}

class _VoiceEnhanceScreenState extends State<VoiceEnhanceScreen> {
  bool _busy = false;
  String? _message;
  double? _progress;
  String? _phase;
  File? _pickedFile;
  String? _pickedName;
  Duration? _pickedDuration;
  AudioItem? _result;

  Future<void> _pickFile() async {
    if (_busy) return;
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: AudioEditService.supportedExtensions,
    );
    if (picked == null || picked.path == null) return;
    final file = File(picked.path!);
    setState(() {
      _pickedFile = null;
      _result = null;
      _message = null;
      _busy = true;
    });
    try {
      final duration = await AudioEditService.probeDuration(file);
      if (!mounted) return;
      setState(() {
        _pickedFile = file;
        _pickedName = picked.name;
        _pickedDuration = duration;
      });
    } catch (e) {
      if (mounted) setState(() => _message = 'Could not read file: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enhance() async {
    final picked = _pickedFile;
    if (picked == null || _busy) return;
    if (!widget.coins.canAfford(voiceEnhanceCostCoins)) {
      setState(
        () => _message = 'Not enough coins — open the Coins tab to earn more.',
      );
      return;
    }
    final spent = await widget.coins.spend(
      voiceEnhanceCostCoins,
      reason: 'voice_enhance',
    );
    if (!spent) {
      if (mounted) {
        setState(
          () =>
              _message = 'Not enough coins — open the Coins tab to earn more.',
        );
      }
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
      _result = null;
      _progress = 0;
      _phase = 'Preparing…';
    });
    final Directory tmp = await Directory.systemTemp.createTemp(
      'voice_enhance_',
    );
    try {
      // 1. Model pack (first use only — free, download-once).
      setState(() => _phase = 'Downloading AI model (first use only)…');
      final models = await Dfn3Pack.ensurePack(
        onProgress: (double p) {
          if (mounted) setState(() => _progress = p * 0.3);
        },
      );
      if (models == null) {
        throw Exception(
          'Could not download the AI model — check your connection.',
        );
      }
      // 2. Decode to 48 kHz mono WAV (DFN3's native format).
      setState(() {
        _phase = 'Preparing audio…';
        _progress = 0.35;
      });
      final File wav48 = File('${tmp.path}/in48.wav');
      await _runFfmpeg(<String>[
        '-y',
        '-i',
        picked.path,
        '-vn',
        '-ac',
        '1',
        '-ar',
        '48000',
        '-c:a',
        'pcm_s16le',
        wav48.path,
      ]);
      // 3. DFN3 denoise (on-device, isolate — the UI stays live).
      setState(() {
        _phase = 'Removing noise…';
        _progress = 0.5;
      });
      final File denoised = File('${tmp.path}/denoised.wav');
      final bool ok = await compute(dfn3IsolateJob, <dynamic>[
        models.enc.path,
        models.erbDec.path,
        models.dfDec.path,
        wav48.path,
        denoised.path,
      ]);
      if (!ok) throw Exception('Voice enhance failed — try again.');
      // 4. Polish chain (EQ -> compressor -> loudnorm -16 LUFS)
      //    and encode to MP3, exactly like Jaani's Voice Enhance.
      setState(() {
        _phase = 'Polishing…';
        _progress = 0.85;
      });
      final File mp3 = File('${tmp.path}/enhanced.mp3');
      await _runFfmpeg(<String>[
        '-y',
        '-i',
        denoised.path,
        '-vn',
        '-af',
        'highpass=f=80,lowpass=f=15000,'
            'equalizer=f=3000:width_type=o:width=1.5:g=2,'
            'acompressor=threshold=-18dB:ratio=3:attack=5:release=100,'
            'loudnorm=I=-16:TP=-1.5:LRA=11',
        '-c:a',
        'libmp3lame',
        '-b:a',
        '192k',
        mp3.path,
      ]);
      final List<int> bytes = await mp3.readAsBytes();
      if (bytes.isEmpty) throw Exception('Enhance produced an empty file.');
      final String base = (_pickedName ?? 'audio').contains('.')
          ? _pickedName!.substring(0, _pickedName!.lastIndexOf('.'))
          : (_pickedName ?? 'audio');
      final AudioItem item = await widget.library.saveFile(
        title: '$base (enhanced)',
        bytes: bytes,
        ext: 'mp3',
      );
      if (!mounted) return;
      setState(() {
        _result = item;
        _progress = 1.0;
        _phase = null;
      });
    } catch (e) {
      // Refund in full on any failure (download / enhance / encode).
      await widget.coins.add(
        voiceEnhanceCostCoins,
        reason: 'voice_enhance_refund',
      );
      if (mounted) {
        setState(() {
          _message = 'Enhance failed: $e';
          _progress = null;
          _phase = null;
        });
      }
    } finally {
      try {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      } catch (_) {}
      if (mounted) setState(() => _busy = false);
    }
  }

  static Future<void> _runFfmpeg(List<String> args) async {
    final Completer<FFmpegSession> completer = Completer<FFmpegSession>();
    final FFmpegSession session = await FFmpegKit.executeWithArgumentsAsync(
      args,
      (FFmpegSession s) {
        if (!completer.isCompleted) completer.complete(s);
      },
    );
    final FFmpegSession done = await completer.future.timeout(
      const Duration(minutes: 5),
      onTimeout: () {
        unawaited(FFmpegKit.cancel(session.getSessionId()));
        throw TimeoutException('Audio processing timed out after 5 minutes.');
      },
    );
    final returnCode = await done.getReturnCode();
    if (!ReturnCode.isSuccess(returnCode)) {
      throw Exception(
        'Audio processing failed (code ${returnCode?.getValue()})',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Voice Enhance')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          const ToolDashboardHeader(
            icon: Icons.graphic_eq,
            title: 'Voice Enhance',
            subtitle: 'AI se background noise khatam, awaz saaf.',
          ),
          const SizedBox(height: 16),
          const Text(
            'Remove background noise from your voice with AI '
            '(DeepFilterNet 3, on-device). Pick a WAV or MP3 file — '
            'the enhanced audio is saved to My Audio.',
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _busy ? null : _pickFile,
            icon: const Icon(Icons.audio_file),
            label: Text(_pickedName ?? 'Pick an audio file'),
          ),
          if (_pickedDuration != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Duration: ${_pickedDuration!.inMinutes}:'
                '${(_pickedDuration!.inSeconds % 60).toString().padLeft(2, '0')}',
              ),
            ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: (_pickedFile == null || _busy) ? null : _enhance,
            icon: const Icon(Icons.auto_fix_high),
            label: const Text('Enhance Voice ($voiceEnhanceCostCoins coins)'),
          ),
          if (_busy) ...<Widget>[
            const SizedBox(height: 16),
            if (_phase != null) Text(_phase!),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: _progress),
          ],
          if (_message != null) ...<Widget>[
            const SizedBox(height: 16),
            Text(_message!, style: const TextStyle(color: Colors.red)),
          ],
          if (_result != null) ...<Widget>[
            const SizedBox(height: 16),
            const Text(
              'Enhanced audio saved to My Audio.',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            AudioPlayerBar(
              file: File(_result!.filePath),
              title: _result!.title,
            ),
          ],
        ],
      ),
    );
  }
}
