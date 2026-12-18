import 'package:flutter/widgets.dart';

/// A part of the app that is turned on and off as a whole, among the Plugins
/// page's Features: the scheduled tasks, say. Unlike an agent plugin (a
/// kernel, lib/kernel/plugins/), it is built into the app; what has one
/// registers it ([FeaturePlugins.register]), and nothing else names it.
@immutable
class FeaturePlugin {
  const FeaturePlugin({
    required this.id,
    required this.icon,
    required this.label,
    required this.description,
    required this.start,
    this.changes,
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
}

/// The [FeaturePlugin]s, in the order they were registered, each on unless
/// the user turned it off (which is kept, see [restore]).
abstract final class FeaturePlugins {
  static final List<FeaturePlugin> _plugins = [];
  static final Map<String, VoidCallback> _stops = {};
  static final Set<String> _off = {};
  static void Function(List<String> off)? _keep;
  static final _Changes _changes = _Changes();

  /// The global storage's key of the ids the user has off.
  static const offKey = 'features.off';

  /// Tells of one registered, or turned on or off.
  static Listenable get changes => _changes;

  static List<FeaturePlugin> get all => List.unmodifiable(_plugins);

  /// [off]: the ids the user had off when the app last ran; [keep] keeps
  /// them as they change. Before the first [register].
  static void restore(
    Iterable<String> off,
    void Function(List<String> off) keep,
  ) {
    _off
      ..clear()
      ..addAll(off);
    _keep = keep;
  }

  /// Registers [plugin], and turns it on unless the user has it off.
  static void register(FeaturePlugin plugin) {
    _stops.remove(plugin.id)?.call();
    _plugins
      ..removeWhere((other) => other.id == plugin.id)
      ..add(plugin);
    if (!_off.contains(plugin.id)) _stops[plugin.id] = plugin.start();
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

  /// Turns the one of [id] on or off, as the user asks: kept.
  static void setOn(String id, bool on) {
    final plugin = _plugins.where((plugin) => plugin.id == id).firstOrNull;
    if (plugin == null || on == isOn(id)) return;
    if (on) {
      _off.remove(id);
      _stops[id] = plugin.start();
    } else {
      _off.add(id);
      _stops.remove(id)?.call();
    }
    _keep?.call(_off.toList());
    _changes.notify();
  }
}

class _Changes extends ChangeNotifier {
  void notify() => notifyListeners();
}
