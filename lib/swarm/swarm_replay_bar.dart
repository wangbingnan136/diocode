import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat/widgets/hover_builder.dart';
import '../l10n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/codicons.dart';

/// Goes back through a swarm's posts under its graph: to the start, one back
/// or on, by itself, to any of them, and to how it is now. Upstream's.
class SwarmReplayBar extends StatelessWidget {
  const SwarmReplayBar({
    super.key,
    required this.count,
    required this.at,
    required this.playing,
    required this.onShow,
    required this.onPlay,
  });

  /// How many posts there are; and how many are shown, null for now.
  final int count;
  final int? at;
  final bool playing;
  final ValueChanged<int?> onShow;

  /// Has it go on by itself, or stop.
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final shown = at ?? count;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 1, 12, 6),
      child: Row(
        children: [
          _Button(
            icon: Icons.first_page_rounded,
            tooltip: l10n.swarmReplayFirst,
            onTap: shown == 0 ? null : () => onShow(0),
          ),
          _Button(
            icon: Codicons.chevronLeft,
            tooltip: l10n.swarmReplayBack,
            onTap: shown == 0 ? null : () => onShow(shown - 1),
          ),
          _Button(
            icon: playing ? Codicons.debugPause : Codicons.debugStart,
            tooltip: playing ? l10n.swarmPause : l10n.swarmReplayPlay,
            onTap: count == 0 ? null : onPlay,
          ),
          _Button(
            icon: Codicons.chevronRight,
            tooltip: l10n.swarmReplayNext,
            onTap: shown == count ? null : () => onShow(shown + 1),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _Track(
              count: count,
              shown: shown,
              live: at == null,
              onShow: onShow,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$shown/$count',
            style: TextStyle(
              color: AppColors.textFaint,
              fontSize: 10.5,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 8),
          _Now(on: at == null, onTap: () => onShow(null)),
        ],
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button({required this.icon, required this.tooltip, this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: HoverBuilder(
      cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      builder: (context, hovered) => Semantics(
        button: true,
        enabled: onTap != null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: hovered && onTap != null ? AppColors.hover : null,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Icon(
              icon,
              size: 14,
              color: onTap == null ? AppColors.textFaint : AppColors.text,
            ),
          ),
        ),
      ),
    ),
  );
}

/// All the posts, up to the one shown filled. Not Material's Slider: upstream
/// has it break the desktop's accessibility tree (its overlay, once hidden).
class _Track extends StatelessWidget {
  const _Track({
    required this.count,
    required this.shown,
    required this.live,
    required this.onShow,
  });

  final int count, shown;
  final bool live;
  final ValueChanged<int?> onShow;

  static const _thumb = 9.0;

  void _go(int to) {
    final at = to.clamp(0, count);
    if (at != shown || live) onShow(at);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final to = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => shown - 1,
      LogicalKeyboardKey.arrowRight => shown + 1,
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => count,
      _ => null,
    };
    if (to == null) return KeyEventResult.ignored;
    _go(to);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Semantics(
    slider: true,
    value: '$shown/$count',
    increasedValue: shown < count ? '${shown + 1}/$count' : null,
    decreasedValue: shown > 0 ? '${shown - 1}/$count' : null,
    onIncrease: shown < count ? () => _go(shown + 1) : null,
    onDecrease: shown > 0 ? () => _go(shown - 1) : null,
    child: Focus(
      onKeyEvent: _onKey,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: LayoutBuilder(
          builder: (context, room) {
            final length = math.max(1.0, room.maxWidth - _thumb);
            final along = count == 0 ? 0.0 : length * shown / count;
            final color = live ? AppColors.textMuted : AppColors.accent;
            void seek(Offset at) =>
                _go(((at.dx - _thumb / 2) / length * count).round());
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (tap) {
                Focus.of(context).requestFocus();
                seek(tap.localPosition);
              },
              onHorizontalDragUpdate: (drag) => seek(drag.localPosition),
              child: SizedBox(
                height: 24,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    for (final (width, color) in [
                      (length, AppColors.partBorder),
                      (along, color),
                    ])
                      Positioned(
                        left: _thumb / 2,
                        width: width,
                        child: Container(height: 2, color: color),
                      ),
                    Positioned(
                      left: along,
                      child: Container(
                        width: _thumb,
                        height: _thumb,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

/// Whether the graph is as it is now, and the way there.
class _Now extends StatelessWidget {
  const _Now({required this.on, required this.onTap});

  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = on ? AppColors.added : AppColors.textMuted;
    return HoverBuilder(
      cursor: SystemMouseCursors.click,
      builder: (context, hovered) => Semantics(
        button: true,
        selected: on,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: on
                  ? color.withValues(alpha: 0.14)
                  : hovered
                  ? AppColors.hover
                  : null,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: on
                    ? color.withValues(alpha: 0.42)
                    : AppColors.partBorder,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  context.l10n.swarmReplayNow,
                  style: TextStyle(color: color, fontSize: 10.5, height: 1.2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
