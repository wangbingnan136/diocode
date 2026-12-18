import 'package:flutter/material.dart';

import '../chat/widgets/hover_builder.dart';
import '../theme/app_theme.dart';
import '../theme/codicons.dart';

/// One of the Plugins list's tabs: its label, how many it has, and a dot for
/// something worth a look in it (a plugin ready to install).
@immutable
class PluginListTab {
  const PluginListTab({
    required this.id,
    required this.label,
    required this.count,
    this.dot = false,
  });

  final String id;
  final String label;
  final int count;
  final bool dot;
}

/// The Plugins list's tabs, side by side at equal widths: the plugins the
/// user has, and the ones to get.
class PluginListTabs extends StatelessWidget {
  const PluginListTabs({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelect,
  });

  final List<PluginListTab> tabs;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(2),
    decoration: BoxDecoration(
      color: AppColors.bubbleFill,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: AppColors.partBorder),
    ),
    child: Row(
      children: [
        for (final tab in tabs)
          Expanded(
            child: HoverBuilder(
              cursor: SystemMouseCursors.click,
              builder: (context, hovered) {
                final on = tab.id == selected;
                final color = on || hovered
                    ? AppColors.textPrimary
                    : AppColors.textMuted;
                return GestureDetector(
                  key: ValueKey('plugins-tab:${tab.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect(tab.id),
                  child: Container(
                    height: 26,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: on ? AppColors.hover : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            tab.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: color,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${tab.count}',
                          style: TextStyle(
                            color: on
                                ? AppColors.textMuted
                                : AppColors.textFaint,
                            fontSize: 12,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (tab.dot) ...[
                          const SizedBox(width: 6),
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: AppColors.added,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                      ],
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

/// The kinds the Plugins list is narrowed to, as pills in a row that scrolls
/// when it is too narrow for them: [selected] null is the first, all of them.
class PluginKindPills extends StatelessWidget {
  const PluginKindPills({
    super.key,
    required this.all,
    required this.kinds,
    required this.selected,
    required this.onSelect,
  });

  /// The label of the pill for all kinds.
  final String all;

  /// Each kind's id and label.
  final List<(String id, String label)> kinds;
  final String? selected;
  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final (id, label) in <(String?, String)>[(null, all), ...kinds])
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: HoverBuilder(
              cursor: SystemMouseCursors.click,
              builder: (context, hovered) {
                final on = id == selected;
                return GestureDetector(
                  key: ValueKey('plugins-kind:${id ?? 'all'}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect(id),
                  child: Container(
                    height: 24,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: on
                          ? AppColors.accent
                          : (hovered ? AppColors.hover : Colors.transparent),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: on ? AppColors.accent : AppColors.partBorder,
                      ),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        color: on
                            ? AppColors.background
                            : (hovered
                                  ? AppColors.textPrimary
                                  : AppColors.textMuted),
                        fontSize: 12,
                        fontWeight: on ? FontWeight.w500 : FontWeight.w400,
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

/// How many plugins the list shows, and the one action on all its groups
/// (fold them, or unfold them).
class PluginListSummary extends StatelessWidget {
  const PluginListSummary({
    super.key,
    required this.text,
    required this.action,
    required this.onAction,
    this.trailing,
  });

  final String text;
  final String action;
  final VoidCallback onAction;

  /// What follows the action, at the row's end.
  final Widget? trailing;

  // As tall with [trailing] as without: the list does not move between tabs.
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 20,
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: AppColors.textMuted, fontSize: 12),
          ),
        ),
        HoverBuilder(
          cursor: SystemMouseCursors.click,
          builder: (context, hovered) => GestureDetector(
            key: const ValueKey('plugins-fold-all'),
            behavior: HitTestBehavior.opaque,
            onTap: onAction,
            child: Text(
              action,
              style: TextStyle(
                color: hovered ? AppColors.textPrimary : AppColors.textMuted,
                fontSize: 12,
              ),
            ),
          ),
        ),
        if (trailing case final trailing?) ...[
          const SizedBox(width: 6),
          trailing,
        ],
      ],
    ),
  );
}

/// A group of the Plugins list's rows, folded and unfolded from its header:
/// its name, a word about it, and how many it has.
class PluginGroupHeader extends StatelessWidget {
  const PluginGroupHeader({
    super.key,
    required this.id,
    required this.title,
    required this.count,
    required this.folded,
    required this.onTap,
    this.hint,
    this.accent,
  });

  final String id;
  final String title;
  final int count;
  final bool folded;
  final VoidCallback onTap;
  final String? hint;

  /// The title's color, for a group that stands out; the muted one's
  /// otherwise.
  final Color? accent;

  @override
  Widget build(BuildContext context) => HoverBuilder(
    cursor: SystemMouseCursors.click,
    builder: (context, hovered) => GestureDetector(
      key: ValueKey('plugins-group:$id'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: hovered ? AppColors.hover : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            AnimatedRotation(
              turns: folded ? 0 : 0.25,
              duration: const Duration(milliseconds: 160),
              child: Icon(
                Codicons.chevronRight,
                size: 13,
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: accent ?? AppColors.textMuted,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (hint case final hint?) ...[
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppColors.textFaint, fontSize: 12),
                ),
              ),
            ],
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: AppColors.bubbleFill,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: AppColors.partBorder),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 11.5,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A group's rows, each with rounded corners and a little room between
/// them, in place of the one card the list had them in.
class PluginGroupRows extends StatelessWidget {
  const PluginGroupRows({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, top: 2),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, child) in children.indexed)
          Padding(
            padding: EdgeInsets.only(top: i > 0 ? 2 : 0),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: child,
            ),
          ),
      ],
    ),
  );
}
