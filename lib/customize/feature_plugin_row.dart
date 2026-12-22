import 'package:flutter/material.dart';

import '../feature_plugins.dart';
import '../kernel/plugins/plugin_manifest.dart';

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
