import 'package:flutter/material.dart';

/// Fixed bottom tool row (v1.0.14) — the Jaani Studio News Maker
/// pattern, shared by TTS Studio, the caption editors and the
/// Converter.
///
/// - Row: 76 px tall, horizontally scrollable, 64 px icon-over-label
///   items. Tap opens the tool's panel in the fixed slot above the
///   row; tap again closes it. One panel at a time.
/// - Panel slot: the caller shows its panel in a [SizedBox] of
///   [lowerZoneHeight] above this row; the panel scrolls internally.
/// - Keyboard: [lowerZoneHeight] is the News Maker formula
///   (`news_maker_screen.dart:417-440`) — base 212 px (<700 px
///   screens) / 272 px, shrinking to `bodyH − 133` (fixed chrome:
///   app bar 56 + tool row 84 + 1 border) while the keyboard is open,
///   so the outer Column can never overflow. Do NOT copy the
///   Video/Photo fixed heights (no `viewInsets` handling — the
///   pattern that produced Jaani's own keyboard-overflow bug).
///
/// Inside pushed tools this row replaces the Unity banner as
/// `bottomNavigationBar` (the banner stays on Home only).

/// One item in the fixed tool row.
class BottomToolItem {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// False = shown dimmed and not tappable (e.g. Undo with an empty
  /// stack).
  final bool enabled;

  /// Small badge such as PRO or 100.
  final String? badge;

  const BottomToolItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.enabled = true,
    this.badge,
  });
}

/// The 76 px fixed tool row.
class BottomToolRow extends StatelessWidget {
  final List<BottomToolItem> items;

  /// Key of the currently open tool (its item renders selected), or
  /// null when no panel is open. Items are matched by index when
  /// [selectedIndex] is given, else by [selectedLabel].
  final int? selectedIndex;

  const BottomToolRow({super.key, required this.items, this.selectedIndex});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 84,
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(top: BorderSide(color: Colors.grey.shade300)),
      ),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        itemCount: items.length,
        itemBuilder: (context, i) {
          final item = items[i];
          final selected = selectedIndex == i;
          return SizedBox(
            width: 72,
            child: InkWell(
              onTap: item.enabled ? item.onTap : null,
              borderRadius: BorderRadius.circular(10),
              child: Opacity(
                opacity: item.enabled ? 1 : 0.4,
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    color: selected
                        ? Theme.of(context).colorScheme.primary
                              .withValues(alpha: 0.12)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: selected
                          ? Theme.of(context).colorScheme.primary
                          : Colors.transparent,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Icon(
                            item.icon,
                            size: 25,
                            color: selected
                                ? Theme.of(context).colorScheme.primary
                                : null,
                          ),
                          if (item.badge != null)
                            Positioned(
                              top: -7,
                              right: -18,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.amber,
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Text(
                                  item.badge!,
                                  style: const TextStyle(
                                    color: Colors.black,
                                    fontSize: 8,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: selected
                              ? Theme.of(context).colorScheme.primary
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Header for a tool panel: ✗ close + name + ✓ Apply. The panel body
/// (scrollable) goes below it, inside the fixed-height slot.
class BottomToolPanelHeader extends StatelessWidget {
  final String title;
  final VoidCallback onClose;
  final VoidCallback? onApply;
  final bool dark;

  const BottomToolPanelHeader({
    super.key,
    required this.title,
    required this.onClose,
    this.onApply,
    this.dark = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          icon: Icon(Icons.close, size: 20, color: dark ? Colors.white : null),
          tooltip: 'Close',
          onPressed: onClose,
        ),
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 15,
              color: dark ? Colors.white : null,
            ),
          ),
        ),
        if (onApply != null)
          TextButton.icon(
            onPressed: onApply,
            icon: const Icon(Icons.check, size: 18),
            label: const Text('Apply'),
          ),
      ],
    );
  }
}

/// Keyboard-aware height of the panel slot under the preview (News
/// Maker `_lowerZoneHeight`, copied verbatim in concept — see the
/// file doc). Keyboard closed: exactly the old heights (212 / 272).
/// Keyboard open: shrinks to what fits, never below 0.
double lowerZoneHeight(BuildContext context) {
  final mq = MediaQuery.of(context);
  final base = mq.size.height < 700 ? 212.0 : 272.0;
  final keyboard = mq.viewInsets.bottom;
  if (keyboard <= 0) return base;
  // Fixed chrome around the zone while the keyboard is open:
  // app bar 56 + tool row 84 + 1 for the bottom container's top
  // border = 141.
  const fixedChrome = 141.0;
  final bodyH = mq.size.height - keyboard - mq.padding.top - mq.padding.bottom;
  final fits = bodyH - fixedChrome;
  if (fits >= base) return base;
  return fits.clamp(0.0, base);
}
