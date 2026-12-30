import 'package:flutter/widgets.dart';

import 'update/version.dart';

/// What is turned on and off as a whole, among the Plugins page's Features:
/// a part of the app (the scheduled tasks, say), or a tool the plugins
/// catalog lists (lib/tool_plugins/). Unlike an agent plugin (a kernel,
/// lib/kernel/plugins/), nothing of it is installed; what has one registers
/// it ([FeaturePlugins.register]), and nothing else names it.
@immutable
class FeaturePlugin {
  const FeaturePlugin({
    required this.id,
    required this.icon,
    required this.label,
    required this.description,
    required this.start,
    this.changes,
    this.iconBuilder,
    this.builtIn = true,
    this.activationSource,
    this.updates,
  });

  /// Tells it from the others (one registered again takes its place); kept
  /// while the user has it off.
  final String id;

  final IconData icon;

  final String Function(BuildContext context) label;

  /// What it does, in a line under its name.
  final String Function(BuildContext context) description;

  /// Turns it on: registers what it has (a page, tools for agents) and
  /// starts what it runs. What it returns turns it off again, its data kept.
  final VoidCallback Function() start;

  /// Tells of what [description] says changing (a version it follows, say),
  /// for where it shows.
  final Listenable? changes;

  /// Its own picture, drawn in place of [icon] where it has one.
  final Widget Function(double size, Color color)? iconBuilder;

  /// A part of the app: on until the user turns it off. One that is not (a
  /// tool of the catalog, which downloads and runs a program) is off until
  /// the user turns it on.
  final bool builtIn;

  /// For downloaded tools, a different publisher or executable needs a
  /// fresh opt-in even when the catalog reuses the same id.
  final String? activationSource;
  String get _activationKey =>
      activationSource == null ? id : '$id|$activationSource';

  /// How it follows the repository it comes from; null for a part of the app.
  final FeatureUpdates? updates;
}

/// The version of a [FeaturePlugin] that is here, the one its repository has,
/// and how that one is taken up.
@immutable
class FeatureUpdates {
  const FeatureUpdates({
    required this.source,
    required this.version,
    required this.latest,
    required this.check,
    required this.update,
  });

  /// `https://github.com/<owner>/<repository>`.
  final String source;

  /// The one here; null while there is none.
  final String? Function() version;

  /// The one there; null until [check] had it.
  final String? Function() latest;

  /// Asks the repository for its [latest]; throws where it could not be had.
  final Future<void> Function() check;

  /// Takes up the [latest]; throws where that failed, the one here then kept.
  final Future<void> Function() update;
}

/// The [FeaturePlugin]s, in the order they were registered, each on or off
/// as the user last had it (kept, see [restore]), or as it is by default
/// ([FeaturePlugin.builtIn]).
abstract final class FeaturePlugins {
  static final List<FeaturePlugin> _plugins = [];
  static final Map<String, VoidCallback> _stops = {};
  static final Set<String> _off = {};
  static final Set<String> _on = {};
  static void Function(List<String> off)? _keep;
  static void Function(List<String> on)? _keepOn;
  static final _Changes _changes = _Changes();

  /// The global storage's key of the ids the user has off.
  static const offKey = 'features.off';

  /// Saved opt-ins for features that are off by default.
  static const onKey = 'features.on';

  /// Tells of one registered, or turned on or off.
  static Listenable get changes => _changes;

  static List<FeaturePlugin> get all => List.unmodifiable(_plugins);

  /// [off]: the ids the user had off when the app last ran, and [on] the
  /// ones, off by default, they had on; [keep] and [keepOn] keep them as
  /// they change. Before the first [register].
  static void restore(
    Iterable<String> off,
    void Function(List<String> off) keep, {
    Iterable<String> on = const [],
    void Function(List<String> on)? keepOn,
  }) {
    _off
      ..clear()
      ..addAll(off);
    _on
      ..clear()
      ..addAll(on);
    _keep = keep;
    _keepOn = keepOn;
  }

  /// Registers [plugin], and turns it on if the user has it so, or has not
  /// said and it is on by default. One registered again takes the place of
  /// the one of its id, where that was in the order.
  static void register(FeaturePlugin plugin) {
    _stops.remove(plugin.id)?.call();
    final at = _plugins.indexWhere((other) => other.id == plugin.id);
    if (at < 0) {
      _plugins.add(plugin);
    } else {
      _plugins[at] = plugin;
    }
    final wanted = plugin.builtIn
        ? !_off.contains(plugin.id)
        : _on.contains(plugin._activationKey);
    if (wanted) _stops[plugin.id] = plugin.start();
    _changes.notify();
  }

  /// Turns the one of [id] off and forgets it; whether the user had it off
  /// stays kept.
  static void unregister(String id) {
    _stops.remove(id)?.call();
    _plugins.removeWhere((plugin) => plugin.id == id);
    _changes.notify();
  }

  static bool isOn(String id) => _stops.containsKey(id);

  /// The version [plugin] can be updated to, where it is on and a newer one
  /// is out.
  static String? updateOf(FeaturePlugin plugin) => switch (plugin.updates) {
    final updates? when isOn(plugin.id) => AppVersion.newer(
      updates.latest(),
      updates.version(),
    ),
    _ => null,
  };

  /// How many of them a newer version is out for.
  static int get updateCount =>
      _plugins.where((plugin) => updateOf(plugin) != null).length;

  /// Turns the one of [id] on or off, as the user asks: kept.
  static void setOn(String id, bool on) {
    final plugin = _plugins.where((plugin) => plugin.id == id).firstOrNull;
    if (plugin == null || on == isOn(id)) return;
    if (on) {
      _stops[id] = plugin.start();
    } else {
      _stops.remove(id)?.call();
    }
    // Kept as what differs from its default, so that one never touched
    // follows a default that changes.
    if (plugin.builtIn) {
      on ? _off.remove(id) : _off.add(id);
      _keep?.call(_off.toList());
    } else {
      // Keep at most one active source per tool. A plain legacy id does
      // not authorize a download from an unspecified repository.
      _on.removeWhere((key) => key == id || key.startsWith('$id|'));
      if (on) _on.add(plugin._activationKey);
      _keepOn?.call(_on.toList());
    }
    _changes.notify();
  }
}

class _Changes extends ChangeNotifier {
  void notify() => notifyListeners();
}
