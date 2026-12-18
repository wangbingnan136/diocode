import 'package:flutter/material.dart';

import '../chat/widgets/hover_builder.dart';
import '../feature_plugins.dart';
import '../ide/ide_switch.dart';
import '../kernel/plugins/plugin_manifest.dart';
import '../l10n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/workbench_theme.dart' show themeColors;

String _locale(BuildContext context) =>
    Localizations.maybeLocaleOf(context)?.toLanguageTag() ?? 'en';

/// [plugin]'s name as shown: the plugins catalog's where it lists a part of
/// the app ([listing], a [CatalogEntryType.feature] of its id), which is
/// where such a name is kept; the app's own where it does not.
String featurePluginLabel(
  BuildContext context,
  FeaturePlugin plugin,
  CatalogEntry? listing,
) => listing?.labelFor(_locale(context)) ?? plugin.label(context);

/// What [plugin] does, as shown: the catalog's words, as [featurePluginLabel].
String featurePluginDescription(
  BuildContext context,
  FeaturePlugin plugin,
  CatalogEntry? listing,
) => switch (listing?.descriptionFor(_locale(context))) {
  final text? when text.isNotEmpty => text,
  _ => plugin.description(context),
};

/// A [FeaturePlugin]'s row among the Plugins list's: its icon, its name over
/// what it does, and the switch that turns it on and off. Picked, its detail
/// shows beside the list.
class FeaturePluginRow extends StatelessWidget {
  const FeaturePluginRow({
    super.key,
    required this.plugin,
    this.listing,
    this.selected = false,
    this.onSelect,
  });

  final FeaturePlugin plugin;

  /// What the plugins catalog says of it, if it lists it
  /// ([featurePluginLabel]).
  final CatalogEntry? listing;
  final bool selected;
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([FeaturePlugins.changes, plugin.changes]),
    builder: (context, _) {
      final on = FeaturePlugins.isOn(plugin.id);
      final label = featurePluginLabel(context, plugin, listing);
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
                        featurePluginDescription(context, plugin, listing),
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
    child:
        plugin.iconBuilder?.call(size * 0.64, AppColors.textMuted) ??
        Icon(plugin.icon, size: size * 0.54, color: AppColors.textMuted),
  );
}

/// The [FeaturePlugin]s whose name or description, as shown ([listings]:
/// what the catalog says of each, by id), has [query] (lowercase; all of
/// them for none), for the Plugins page's search.
List<FeaturePlugin> featurePluginsMatching(
  BuildContext context,
  String query, [
  Map<String, CatalogEntry> listings = const {},
]) => [
  for (final plugin in FeaturePlugins.all)
    if (query.isEmpty ||
        plugin.id.contains(query) ||
        featurePluginLabel(
          context,
          plugin,
          listings[plugin.id],
        ).toLowerCase().contains(query) ||
        featurePluginDescription(
          context,
          plugin,
          listings[plugin.id],
        ).toLowerCase().contains(query))
      plugin,
];
