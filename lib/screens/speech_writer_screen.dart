import 'dart:convert';

import 'package:flutter/material.dart';

import '../widgets/tool_dashboard_header.dart';

import '../l10n/strings.dart';
import '../services/ads_service.dart';
import '../services/audio_download_service.dart';
import '../services/audio_library_service.dart';
import '../services/coins_service.dart';
import 'tts_screen.dart';

/// Speech Writer: topic in -> easy Urdu speech text (v1 uses local
/// templates; AI-written speeches are a follow-up). The text can be sent
/// to TTS Studio, where generation costs the normal coins.
/// Writing a speech costs [writeCostCoins] coins flat (v1.0.15).
class SpeechWriterScreen extends StatefulWidget {
  final CoinsService coins;
  final AudioLibraryService library;
  final ValueNotifier<Locale> appLocale;

  /// Coins per speech written (v1.0.15): flat — local template work,
  /// no AI, so the cheapest flat tier.
  static const int writeCostCoins = 10;

  const SpeechWriterScreen({
    super.key,
    required this.coins,
    required this.library,
    required this.appLocale,
  });

  @override
  State<SpeechWriterScreen> createState() => _SpeechWriterScreenState();
}

class _SpeechWriterScreenState extends State<SpeechWriterScreen> {
  final TextEditingController _topicController = TextEditingController();
  final TextEditingController _speechController = TextEditingController();
  String _occasion = 'general';
  String _length = 'medium';

  static const Map<String, String> _occasions = {
    'general': 'General',
    'school': 'School',
    'community': 'Community',
    'eid': 'Eid',
    'independence': 'Independence Day',
  };

  Future<void> _write() async {
    final topic = _topicController.text.trim();
    if (topic.isEmpty) return;
    // Coins (v1.0.15): 10 flat per speech, charged before the text
    // is built. Sending the speech to TTS Studio costs the normal
    // 50/min on top.
    if (!widget.coins.canAfford(SpeechWriterScreen.writeCostCoins)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Not enough coins — open the Coins tab to earn more.'),
        ),
      );
      return;
    }
    final spent = await widget.coins.spend(
      SpeechWriterScreen.writeCostCoins,
      reason: 'speech_write',
    );
    if (!spent) return;
    final occasion = _occasions[_occasion] ?? 'General';
    final long = _length == 'long';
    final points = long
        ? [
            'پہلی بات یہ ہے کہ $topic ہماری زندگی میں بہت اہمیت رکھتا ہے۔',
            'دوسری بات یہ ہے کہ $topic پر عمل کرنے سے ہمارا معاشرہ بہتر ہوتا ہے۔',
            'تیسری بات یہ ہے کہ $topic کے بارے میں ہمیں نوجوانوں کو آگاہ کرنا چاہیے۔',
          ]
        : [
            'پہلی بات یہ ہے کہ $topic ہماری زندگی میں بہت اہمیت رکھتا ہے۔',
            'دوسری بات یہ ہے کہ $topic پر عمل کرنے سے ہمارا معاشرہ بہتر ہوتا ہے۔',
          ];
    final speech = [
      'السلام علیکم! محترم سامعین، آج میں آپ کے سامنے "$topic" ($occasion) کے موضوع پر چند باتیں پیش کروں گا۔',
      ...points,
      'آخر میں میں یہی کہوں گا کہ $topic پر غور کرنا اور اس پر عمل کرنا ہم سب کی ذمہ داری ہے۔ شکریہ!',
    ].join('\n\n');
    setState(() => _speechController.text = speech);
  }

  void _sendToTts() {
    final text = _speechController.text.trim();
    if (text.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TtsScreen(
          coins: widget.coins,
          library: widget.library,
          appLocale: widget.appLocale,
          initialText: text,
          initialLang: 'ur',
        ),
      ),
    );
  }

  /// Download the written speech as a .txt file (v1.0.9): ONE rewarded
  /// ad first, then the file saves to Downloads — same fail-soft gate
  /// as TTS Studio.
  Future<void> _downloadSpeech() async {
    final text = _speechController.text.trim();
    if (text.isEmpty) return;
    final topic = _topicController.text.trim();
    final slug = topic
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    await AudioDownloadService.downloadBytesWithAd(
      context,
      fileName: slug.isEmpty ? 'speech.txt' : 'speech-$slug.txt',
      bytes: utf8.encode(text),
    );
  }

  @override
  void dispose() {
    _topicController.dispose();
    _speechController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final locale = widget.appLocale.value;
    return Scaffold(
      appBar: AppBar(title: Text(AppStrings.tr('speech_writer', locale))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ToolDashboardHeader(
              icon: Icons.edit_note,
              title: 'Speech Writer',
              subtitle: 'Topic dein, taqreer tayyar.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _topicController,
              decoration: InputDecoration(
                labelText: AppStrings.tr('speech_topic', locale),
                hintText: 'مثال: تعلیم کی اہمیت',
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _occasion,
                    decoration: const InputDecoration(labelText: 'Occasion'),
                    items: _occasions.entries.map((e) {
                      return DropdownMenuItem(
                        value: e.key,
                        child: Text(e.value),
                      );
                    }).toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _occasion = v);
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _length,
                    decoration: const InputDecoration(labelText: 'Length'),
                    items: const [
                      DropdownMenuItem(value: 'medium', child: Text('Medium')),
                      DropdownMenuItem(value: 'long', child: Text('Long')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _length = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: _write,
              icon: const Icon(Icons.edit_note),
              label: Text(AppStrings.tr('write_speech', locale)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _speechController,
              maxLines: 12,
              minLines: 6,
              decoration: const InputDecoration(
                hintText: 'Your speech will appear here…',
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _sendToTts,
              icon: const Icon(Icons.mic),
              label: Text(AppStrings.tr('send_to_tts', locale)),
            ),
            if (_speechController.text.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _downloadSpeech,
                icon: const Icon(Icons.download),
                label: Text('${AppStrings.tr('download', locale)} .txt (1 ad)'),
              ),
            ],
            const SizedBox(height: 8),
            const Text(
              'Writing a speech costs 10 coins. v1 writes speeches '
              'from local templates. AI-written speeches are a follow-up.',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ],
        ),
      ),
      bottomNavigationBar: const UnityBannerAdWidget(zone: 'speech_writer'),
    );
  }
}
