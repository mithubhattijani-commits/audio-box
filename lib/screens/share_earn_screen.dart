import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../services/referral_service.dart';

/// Share & Earn screen (v1.0.14, ported from Jaani Studio's
/// `ShareEarnScreen`).
///
/// Shows the user's own referral code + share link, a system Share
/// button, and their stats (people joined, coins earned). The link
/// carries the code INSIDE it — a new user never types anything:
/// install → login → first ad watched → the sharer gets 100 coins
/// (claimed automatically by [ReferralService] on app open; the
/// button here re-checks on demand). A manual code field sits at
/// the bottom as a LAST-RESORT fallback only, for the rare install
/// where no automatic capture channel fired.
class ShareEarnScreen extends StatefulWidget {
  const ShareEarnScreen({super.key});

  @override
  State<ShareEarnScreen> createState() => _ShareEarnScreenState();
}

class _ShareEarnScreenState extends State<ShareEarnScreen> {
  final ReferralService _ref = ReferralService.instance;
  final TextEditingController _manualCode = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _manualCode.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await _ref.ensureMyCode();
    await _ref.syncWithServer();
    if (mounted) setState(() {});
  }

  Future<void> _copy(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$label copied.')),
    );
  }

  Future<void> _share() async {
    await _ref.ensureMyCode();
    if (!mounted) return;
    await SharePlus.instance.share(
      ShareParams(text: _ref.shareText),
    );
  }

  Future<void> _checkRewards() async {
    if (_busy) return;
    setState(() => _busy = true);
    final coins = await _ref.claimRewards();
    await _ref.refreshStats();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          coins > 0
              ? 'Congratulations! You received $coins referral coins.'
              : 'No new reward yet — when someone from your link logs '
                  'in and watches the first ad, 100 coins will come here.',
        ),
      ),
    );
  }

  Future<void> _applyManualCode() async {
    final ok = await _ref.applyManualCode(_manualCode.text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Code applied — log in and watch the first ad; '
                  'the sharer will get 100 coins.'
              : 'This code could not be applied (wrong code, or a code '
                  'is already applied on this phone).',
        ),
      ),
    );
    if (ok) _manualCode.clear();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Share & Earn')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Row(
            children: [
              Icon(Icons.group_add, size: 40, color: Colors.teal),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Doston ko bulayein, coins kamayein',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Share your link — when a friend installs Magic Box from '
            'it, logs in, and watches their first ad, you get '
            '100 coins. One reward per friend, no limit.',
          ),
          const SizedBox(height: 20),
          const Text(
            'Your code',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          ValueListenableBuilder<String?>(
            valueListenable: _ref.myCode,
            builder: (context, code, _) {
              return Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.grey.shade400),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        code ?? '…',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.copy),
                    tooltip: 'Copy code',
                    onPressed: code == null
                        ? null
                        : () => _copy(code, 'Code'),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          const Text(
            'Your link',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          ValueListenableBuilder<String?>(
            valueListenable: _ref.myCode,
            builder: (context, code, _) {
              final link = _ref.shareLink;
              return Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.grey.shade400),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        link,
                        style: const TextStyle(fontSize: 14),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.copy),
                    tooltip: 'Copy link',
                    onPressed: () => _copy(link, 'Link'),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _share,
            icon: const Icon(Icons.share),
            label: const Text('Share my link'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _busy ? null : _checkRewards,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.card_giftcard),
            label: Text(_busy ? 'Checking…' : 'Check my rewards'),
          ),
          const SizedBox(height: 20),
          ValueListenableBuilder<int>(
            valueListenable: _ref.joinedCount,
            builder: (context, joined, _) {
              return ValueListenableBuilder<int>(
                valueListenable: _ref.earnedCoins,
                builder: (context, earned, _) {
                  return ValueListenableBuilder<int>(
                    valueListenable: _ref.pendingClaimCount,
                    builder: (context, pending, _) {
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _Stat(label: 'Joined', value: '$joined'),
                          _Stat(label: 'Earned', value: '$earned'),
                          _Stat(
                            label: 'Pending',
                            value: '$pending',
                          ),
                        ],
                      );
                    },
                  );
                },
              );
            },
          ),
          const SizedBox(height: 24),
          const Divider(),
          const SizedBox(height: 8),
          const Text(
            'Have a friend\'s code? (last resort only)',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          const Text(
            'Only use this if you installed from a link and nothing '
            'was captured automatically.',
            style: TextStyle(color: Colors.grey, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _manualCode,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    hintText: '8-letter code',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _applyManualCode,
                child: const Text('Apply'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final String value;

  const _Stat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
        ),
        Text(label, style: const TextStyle(color: Colors.grey)),
      ],
    );
  }
}
