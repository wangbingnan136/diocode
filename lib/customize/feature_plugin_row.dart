import 'package:flutter/material.dart';

import '../chat/widgets/hover_builder.dart';
import '../feature_plugins.dart';
import '../ide/ide_switch.dart';
import '../l10n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/workbench_theme.dart' show themeColors;

/// A [FeaturePlugin]'s row among the Plugins list's: its icon, its name over
/// what it does, and the switch that turns it on and off. Picked, its detail
/// shows beside the list.
class FeaturePluginRow extends StatelessWidget {
  const FeaturePluginRow({
    super.key,
    required this.plugin,
    this.selected = false,
    this.onSelect,
  });

  final FeaturePlugin plugin;
  final bool selected;
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([FeaturePlugins.changes, plugin.changes]),
    builder: (context, _) {
      final on = FeaturePlugins.isOn(plugin.id);
      final label = plugin.label(context);
      return HoverBuilder(
        cursor: onSelect == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        builder: (context, hovered) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onSelect,
          child: Container(
            color: selected
                ? themeColors['list.inactiveSelectionBackground']
                : (hovered && onSelect != null
                      ? AppColors.hover
                      : Colors.transparent),
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
            child: Row(
              children: [
                FeaturePluginIcon(plugin: plugin, size: 28),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: on
                              ? AppColors.textPrimary
                              : AppColors.textMuted,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        plugin.description(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                IdeSwitch(
                  value: on,
                  semanticLabel: context.l10n.pluginsToggleSemantic(label),
                  onChanged: (value) => FeaturePlugins.setOn(plugin.id, value),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// A [FeaturePlugin]'s icon in its box, [size] wide: the row's, and its
/// detail's larger one.
class FeaturePluginIcon extends StatelessWidget {
  const FeaturePluginIcon({
    super.key,
    required this.plugin,
    required this.size,
  });

  final FeaturePlugin plugin;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: AppColors.bubbleFill,
      border: Border.all(color: AppColors.partBorder, width: 0.5),
      borderRadius: BorderRadius.circular(size / 4),
    ),
    child: Icon(plugin.icon, size: size * 0.54, color: AppColors.textMuted),
  );
}

/// The [FeaturePlugin]s whose name or description has [query] (lowercase;
/// all of them for none), for the Plugins page's search.
List<FeaturePlugin> featurePluginsMatching(
  BuildContext context,
  String query,
) => [
  for (final plugin in FeaturePlugins.all)
    if (query.isEmpty ||
        plugin.id.contains(query) ||
        plugin.label(context).toLowerCase().contains(query) ||
        plugin.description(context).toLowerCase().contains(query))
      plugin,
];
