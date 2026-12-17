import 'package:flutter/widgets.dart';

import 'workspace/workspace.dart';

/// What a [WorkbenchPage] has of the window it shows in.
@immutable
class WorkbenchPageHost {
  const WorkbenchPageHost({required this.workspace, required this.openAgent});

  /// The window's conversations.
  final Workspace workspace;

  /// Shows a conversation in place of the page, and focuses its input.
  final ValueChanged<AgentThread> openAgent;
}

/// A page shown in place of the chat, with its row among the sidebar's
/// (after Stash): the scheduled tasks, say. What has one registers it
/// ([WorkbenchPages.register]) while it can; the window knows none by name,
/// so one more is no change to it.
@immutable
class WorkbenchPage {
  const WorkbenchPage({
    required this.id,
    required this.icon,
    required this.label,
    required this.build,
  });

  /// Tells it from the others (one registered again takes its place).
  final String id;

  /// Its row's icon.
  final IconData icon;

  /// Its row's label.
  final String Function(BuildContext context) label;

  /// It, in place of the chat.
  final Widget Function(BuildContext context, WorkbenchPageHost host) build;
}

/// The [WorkbenchPage]s, in the order they were registered: the sidebar has
/// a row for each, and the window shows the one picked.
abstract final class WorkbenchPages {
  static final List<WorkbenchPage> _pages = [];
  static final _Changes _changes = _Changes();

  /// Tells of one registered or taken back, while the app runs (a feature
  /// turned on or off): the window's rows follow.
  static Listenable get changes => _changes;

  static List<WorkbenchPage> get all => List.unmodifiable(_pages);

  static void register(WorkbenchPage page) {
    _pages
      ..removeWhere((other) => other.id == page.id)
      ..add(page);
    _changes.notify();
  }

  static void unregister(String id) {
    _pages.removeWhere((page) => page.id == id);
    _changes.notify();
  }

  /// The page registered as [id]; null once it is not.
  static WorkbenchPage? byId(String id) {
    for (final page in _pages) {
      if (page.id == id) return page;
    }
    return null;
  }
}

class _Changes extends ChangeNotifier {
  void notify() => notifyListeners();
}
