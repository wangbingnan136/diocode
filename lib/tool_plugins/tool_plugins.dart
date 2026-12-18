import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../feature_plugins.dart';
import '../kernel/claude_code/claude_launch_additions.dart';
import '../kernel/plugins/kernel_plugin_manager.dart';
import '../l10n/l10n.dart';
import 'tool_runtime.dart';
import 'tool_spec.dart';

/// A tool the plugins catalog lists ([entry], a [CatalogEntryType.tool]) as
/// one of the Plugins page's Features: on, the Claude Code sessions started
/// on this machine find the [runtime]'s executable first on their `PATH`,
/// run [spec]'s hooks and are told [spec]'s instructions, and the tool
/// follows its upstream's releases; off, they start as they are and nothing
/// is said. Off until the user turns it on: it downloads and runs a program.
/// The user's own copy of the tool, if they set one up, is not touched.
FeaturePlugin toolFeature(
  CatalogEntry entry,
  ToolSpec spec,
  ToolRuntime runtime, {
  Widget Function(double size, Color color)? iconBuilder,
}) {
  String locale(BuildContext context) =>
      Localizations.maybeLocaleOf(context)?.toLanguageTag() ?? 'en';
  return FeaturePlugin(
    id: entry.id,
    icon: Icons.terminal_rounded,
    iconBuilder: iconBuilder,
    builtIn: false,
    activationSource: '${spec.repository}|${spec.binary}',
    label: (context) => entry.labelFor(locale(context)),
    description: (context) {
      final l10n = context.l10n;
      final name = entry.labelFor(locale(context));
      final hint = entry.descriptionFor(locale(context));
      return switch (runtime.version) {
        final version? => 'v$version · $hint',
        null when runtime.downloading => l10n.toolPluginDownloading(name),
        null when runtime.error != null => l10n.toolPluginFailed(name),
        null => hint,
      };
    },
    changes: runtime,
    start: () {
      ClaudeLaunchAdditions.register(
        entry.id,
        () => switch (runtime.folder) {
          final folder? => ClaudeLaunchAddition(
            path: folder,
            hooks: spec.hooks,
            instructions: spec.instructions,
          ),
          // None kept yet: a hook without it would fail each command.
          null => null,
        },
      );
      unawaited(runtime.follow());
      final timer = Timer.periodic(
        const Duration(hours: 6),
        (_) => unawaited(runtime.follow()),
      );
      return () {
        timer.cancel();
        runtime.cancel();
        ClaudeLaunchAdditions.unregister(entry.id);
      };
    },
  );
}

/// Keeps the [FeaturePlugins] the tools the catalog of [manager] lists, as
/// it is loaded and downloaded again: one that came is registered, one that
/// changed takes its place, one that went is forgotten. Nothing here names a
/// tool: what they are is the catalog's to say.
class ToolPlugins {
  ToolPlugins(this.manager, {ToolRuntime Function(String, ToolSpec)? runtime})
    : _runtime = runtime ?? ToolRuntime.of {
    manager.addListener(sync);
    sync();
  }

  final KernelPluginManager manager;
  final ToolRuntime Function(String id, ToolSpec spec) _runtime;

  /// Each tool registered, by id, as the catalog had it then.
  final Map<String, String> _registered = {};

  void sync() {
    final listed = <String>{};
    for (final entry in manager.listings) {
      if (entry.type != CatalogEntryType.tool) continue;
      final spec = ToolSpec.parse(entry.tool);
      if (spec == null) {
        debugPrint('The catalog\'s tool ${entry.id} is not one: not offered');
        continue;
      }
      // An id a part of the app has stays that part's.
      if (!_registered.containsKey(entry.id) &&
          FeaturePlugins.all.any((plugin) => plugin.id == entry.id)) {
        continue;
      }
      // Only the first valid definition owns the tool and its timer.
      if (!listed.add(entry.id)) continue;
      // The icon too: its file is there only once it was downloaded.
      final icon = manager.catalogIconOf(entry);
      final seen = '${jsonEncode(entry.toJson())}${icon != null}';
      if (_registered[entry.id] == seen) continue;
      _registered[entry.id] = seen;
      FeaturePlugins.register(
        toolFeature(entry, spec, _runtime(entry.id, spec), iconBuilder: icon),
      );
    }
    for (final id in _registered.keys.toSet().difference(listed)) {
      _registered.remove(id);
      FeaturePlugins.unregister(id);
    }
  }

  void dispose() {
    manager.removeListener(sync);
    for (final id in _registered.keys.toList()) {
      FeaturePlugins.unregister(id);
    }
    _registered.clear();
  }
}
