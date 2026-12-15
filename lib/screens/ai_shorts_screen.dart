/// AI Shorts Studio (v1.0.27): script likho, Urdu awaz + captions
/// ke saath 9:16 Short tayyar, gallery mein save. 50 coins/short,
/// fail ho to coins wapas.
library;

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../models/tts_voice.dart';
import '../services/ai_shorts_planner.dart';
import '../services/ai_shorts_render_service.dart';
import '../services/coins_service.dart';
import '../services/tts_service.dart';

class AiShortsScreen extends StatefulWidget {
  final CoinsService coins;
  const AiShortsScreen({super.key, required this.coins});

  @override
  State<AiShortsScreen> createState() => _AiShortsScreenState();
}

class _AiShortsScreenState extends State<AiShortsScreen> {
  final _script = TextEditingController();
  late final List<TtsVoice> _voices = TtsService.availableVoices();
  TtsVoice? _voice;
  AiShortsStyle _style = AiShortsStyle.all.first;
  bool _busy = false;
  String _stage = '';
  double _progress = 0;
  AiShortsResult? _result;

  @override
  void initState() {
    super.initState();
    _voice = _voices.isEmpty ? null : _voices.first;
  }

  @override
  void dispose() {
    _script.dispose();
    super.dispose();
  }

  Future<void> _make() async {
    final script = _script.text.trim();
    final voice = _voice;
    if (script.isEmpty || voice == null || _busy) return;
    if (script.length > AiShortsPlanner.maxScriptChars) {
      _snack(
        'Script ${AiShortsPlanner.maxScriptChars} haroof se chhota rakhein.',
      );
      return;
    }
    const cost = AiShortsPlanner.coinsPerShort;
    if (!widget.coins.canAfford(cost)) {
      _snack('Coins kam hain — pehle coins lein.');
      return;
    }
    setState(() {
      _busy = true;
      _result = null;
      _stage = 'Shuru ho raha hai…';
      _progress = 0;
    });
    final paid = await widget.coins.spend(cost, reason: 'ai_shorts');
    if (!paid) {
      setState(() => _busy = false);
      _snack('Coins kam hain — pehle coins lein.');
      return;
    }
    final result = await AiShortsRenderService.render(
      script: script,
      voice: voice,
      style: _style,
      onProgress: (stage, progress) {
        if (mounted) {
          setState(() {
            _stage = stage;
            _progress = progress;
          });
        }
      },
    );
    if (!result.success && !widget.coins.isAdmin) {
      await widget.coins.add(cost, reason: 'ai_shorts_refund');
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = result;
    });
    _snack(
      result.success
          ? 'Short tayyar hai, gallery mein save ho gayi.'
          : (result.error ?? 'Fail ho gaya, coins wapas mil gaye.'),
    );
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final scenes = AiShortsPlanner.splitScenes(_script.text);
    return Scaffold(
      appBar: AppBar(title: const Text('AI Shorts Studio')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Script likhein (Urdu / Roman / English) — awaz, captions '
            'aur 9:16 video khud ban jayegi. Pehla jumla hook hoga.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _script,
            maxLines: 7,
            maxLength: AiShortsPlanner.maxScriptChars,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: 'Misal: Kya aap jante hain…',
              border: OutlineInputBorder(),
            ),
          ),
          if (scenes.isNotEmpty) Text('${scenes.length} scenes banein ge'),
          const SizedBox(height: 12),
          const Text('Awaz', style: TextStyle(fontWeight: FontWeight.bold)),
          Wrap(
            spacing: 8,
            children: [
              for (final voice in _voices)
                ChoiceChip(
                  label: Text(voice.label),
                  selected: _voice?.id == voice.id,
                  onSelected: (_) => setState(() => _voice = voice),
                ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Background',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final style in AiShortsStyle.all)
                ChoiceChip(
                  label: Text(style.name),
                  selected: _style.name == style.name,
                  onSelected: (_) => setState(() => _style = style),
                ),
            ],
          ),
          const SizedBox(height: 20),
          if (_busy) ...[
            LinearProgressIndicator(value: _progress),
            const SizedBox(height: 8),
            Text(_stage),
            const SizedBox(height: 12),
          ],
          FilledButton.icon(
            onPressed: _busy ? null : _make,
            icon: const Icon(Icons.smart_display),
            label: const Text(
              'Short Banao — ${AiShortsPlanner.coinsPerShort} coins',
            ),
          ),
          if (_result?.success ?? false) ...[
            const SizedBox(height: 16),
            Text('Title: ${_result!.plan?.title ?? ''}'),
            Text((_result!.plan?.hashtags ?? []).join(' ')),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => SharePlus.instance.share(
                ShareParams(files: [XFile(_result!.outputPath!)]),
              ),
              icon: const Icon(Icons.share),
              label: const Text('Share / Upload'),
            ),
          ],
        ],
      ),
    );
  }
}
