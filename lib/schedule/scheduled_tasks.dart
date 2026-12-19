import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../workspace/preference_store.dart';
import 'schedule_lock_stub.dart' if (dart.library.io) 'schedule_lock_io.dart';

/// How often a [ScheduledTask] runs.
enum TaskRepeat {
  /// Every [ScheduledTask.every] minutes.
  minutes,

  /// At [ScheduledTask.minute] past the hours that are a multiple of
  /// [ScheduledTask.every] (every 6: 0:00, 6:00, 12:00, 18:00).
  hourly,

  /// At [ScheduledTask.hour]:[ScheduledTask.minute], every day.
  daily,

  /// At that time, Monday to Friday.
  weekdays,

  /// At that time, on [ScheduledTask.days].
  weekly,
}

/// A prompt sent to one conversation of the user's on a schedule
/// (docs: the sidebar's Scheduled tasks), as Codex's automations are.
@immutable
class ScheduledTask {
  const ScheduledTask({
    required this.id,
    required this.name,
    required this.prompt,
    required this.session,
    required this.since,
    this.repeat = TaskRepeat.daily,
    this.every = 1,
    this.hour = 9,
    this.minute = 0,
    this.days = const {DateTime.monday},
    this.enabled = true,
    this.newChat = false,
    this.lastRun,
  });

  final String id;
  final String name;
  final String prompt;

  /// The conversation it runs in (SessionTools.idOf).
  final String session;
  final TaskRepeat repeat;

  /// Minutes ([TaskRepeat.minutes]) or hours ([TaskRepeat.hourly]).
  final int every;
  final int hour;
  final int minute;

  /// [DateTime.monday]..[DateTime.sunday], for [TaskRepeat.weekly].
  final Set<int> days;
  final bool enabled;

  /// Each run in a new conversation of [session]'s project, not in it.
  final bool newChat;

  /// What its schedule counts from: when it was made, edited or turned on,
  /// so none of those runs it at once for a time already past.
  final DateTime since;
  final DateTime? lastRun;

  /// When it runs next; null while paused, or when it never would.
  DateTime? get next {
    if (!enabled) return null;
    final last = lastRun;
    return nextAfter(last != null && last.isAfter(since) ? last : since);
  }

  /// The first time after [t] its schedule names. Missed runs are not
  /// counted up: one due while the app was closed runs once as it opens.
  DateTime? nextAfter(DateTime t) {
    switch (repeat) {
      case TaskRepeat.minutes:
        return t.add(Duration(minutes: every < 1 ? 1 : every));
      case TaskRepeat.hourly:
        final step = every.clamp(1, 24);
        for (var i = 0; i <= 48; i++) {
          final at = DateTime(t.year, t.month, t.day, t.hour + i, minute);
          if (at.isAfter(t) && at.hour % step == 0) return at;
        }
        return null;
      case TaskRepeat.daily || TaskRepeat.weekdays || TaskRepeat.weekly:
        final on = switch (repeat) {
          TaskRepeat.daily => const {1, 2, 3, 4, 5, 6, 7},
          TaskRepeat.weekdays => const {1, 2, 3, 4, 5},
          _ => days,
        };
        for (var i = 0; i <= 7; i++) {
          final at = DateTime(t.year, t.month, t.day + i, hour, minute);
          if (at.isAfter(t) && on.contains(at.weekday)) return at;
        }
        return null;
    }
  }

  ScheduledTask copyWith({
    String? name,
    String? prompt,
    String? session,
    TaskRepeat? repeat,
    int? every,
    int? hour,
    int? minute,
    Set<int>? days,
    bool? enabled,
    bool? newChat,
    DateTime? since,
    DateTime? lastRun,
  }) => ScheduledTask(
    id: id,
    name: name ?? this.name,
    prompt: prompt ?? this.prompt,
    session: session ?? this.session,
    repeat: repeat ?? this.repeat,
    every: every ?? this.every,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
    days: days ?? this.days,
    enabled: enabled ?? this.enabled,
    newChat: newChat ?? this.newChat,
    since: since ?? this.since,
    lastRun: lastRun ?? this.lastRun,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'prompt': prompt,
    'session': session,
    'repeat': repeat.name,
    'every': every,
    'hour': hour,
    'minute': minute,
    'days': days.toList()..sort(),
    'enabled': enabled,
    'newChat': newChat,
    'since': since.toIso8601String(),
    if (lastRun case final last?) 'lastRun': last.toIso8601String(),
  };

  /// As [toJson] wrote it; null for what is not a task.
  static ScheduledTask? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final prompt = json['prompt'];
    final session = json['session'];
    final since = DateTime.tryParse('${json['since']}');
    if (id is! String || prompt is! String || session is! String) return null;
    if (since == null) return null;
    int number(String key, int fallback) => switch (json[key]) {
      final int value => value,
      _ => fallback,
    };
    return ScheduledTask(
      id: id,
      name: json['name'] is String ? json['name'] as String : '',
      prompt: prompt,
      session: session,
      repeat: TaskRepeat.values.asNameMap()[json['repeat']] ?? TaskRepeat.daily,
      every: number('every', 1),
      hour: number('hour', 9),
      minute: number('minute', 0),
      days: {
        if (json['days'] case final List<Object?> days)
          for (final day in days)
            if (day is int && day >= 1 && day <= 7) day,
      },
      enabled: json['enabled'] != false,
      newChat: json['newChat'] == true,
      since: since,
      lastRun: DateTime.tryParse('${json['lastRun']}'),
    );
  }
}

/// The user's scheduled tasks, kept in the data folder's state/ and run
/// while the app is open: each, once due, is handed to [deliver].
class ScheduledTasks extends ChangeNotifier {
  ScheduledTasks({
    required this.store,
    required this.deliver,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static ScheduledTasks? current;

  static const fileName = 'scheduled-tasks.json';

  final PreferenceStore store;
  late final String? _path = schedulePath(store);
  int _revision = 0;

  /// Sends [task]'s prompt to its conversation: the id that conversation
  /// goes by now, or null when it cannot take it now (gone, waiting on the
  /// user, at work and taking nothing): tried again on the next tick.
  final Future<String?> Function(ScheduledTask task) deliver;
  final DateTime Function() _clock;

  List<ScheduledTask> _tasks = const [];
  List<ScheduledTask> get tasks => _tasks;

  Timer? _timer;
  final Set<String> _running = {};

  // A stop invalidates pending reads and ticks, even across a quick restart.
  int _generation = 0;

  Future<void> start() async {
    final generation = ++_generation;
    await load();
    if (generation != _generation) return;
    _timer ??= Timer.periodic(const Duration(seconds: 30), (_) => tick());
    unawaited(tick());
  }

  Future<void> load() async {
    final generation = _generation;
    final revision = _revision;
    final tasks = await _read();
    if (generation != _generation || revision != _revision) return;
    _tasks = tasks;
    notifyListeners();
  }

  Future<List<ScheduledTask>> _read() async {
    final json = await store.read();
    return [
      if (json['tasks'] case final List<Object?> tasks)
        for (final task in tasks) ?ScheduledTask.fromJson(task),
    ];
  }

  Future<void> _write(List<ScheduledTask> tasks) => store.write({
    'tasks': [for (final task in tasks) task.toJson()],
  });

  ScheduledTask? byId(String id) =>
      _tasks.where((task) => task.id == id).firstOrNull;

  /// Adds [task], or puts it in place of the one of its id.
  void save(ScheduledTask task) {
    final at = _tasks.indexWhere((t) => t.id == task.id);
    _tasks = [
      for (final t in _tasks) t.id == task.id ? task : t,
      if (at < 0) task,
    ];
    _changed(task.id, task);
  }

  void remove(String id) {
    _tasks = [
      for (final t in _tasks)
        if (t.id != id) t,
    ];
    _changed(id, null);
  }

  /// Pauses or resumes it: resumed, it counts from now.
  void setEnabled(String id, bool enabled) {
    if (byId(id) case final task? when task.enabled != enabled) {
      save(task.copyWith(enabled: enabled, since: enabled ? _clock() : null));
    }
  }

  /// Runs the tasks that are due.
  Future<void> tick() async {
    final generation = _generation;
    // Two windows can have the same stale snapshot. Recheck the due time
    // under the same lock that protects delivery and its persisted result.
    if (_path case final path?) {
      try {
        final revision = _revision;
        await withScheduleLock(path, () async {
          if (generation != _generation || revision != _revision) return;
          final stored = await _read();
          if (generation != _generation || revision != _revision) return;
          if (jsonEncode(_tasks) != jsonEncode(stored)) {
            _tasks = stored;
            notifyListeners();
          }
          await _tick(generation);
        });
      } on Object catch (error) {
        debugPrint('Could not run scheduled tasks: $error');
      }
      return;
    }
    await _tick(generation);
  }

  Future<void> _tick(int generation) async {
    final now = _clock();
    for (final task in _tasks) {
      if (generation != _generation) return;
      // A previous delivery may have yielded to an edit, pause, or another
      // tick. Only run the exact revision whose due time we are checking.
      if (!identical(byId(task.id), task)) continue;
      if (task.next case final next? when !now.isBefore(next)) {
        await _deliver(task.id);
      }
    }
  }

  /// Runs it now, due or not; false when it could not be delivered.
  Future<bool> run(String id) async {
    if (_path case final path?) {
      final generation = _generation;
      final revision = _revision;
      return withScheduleLock(path, () async {
        final stored = await _read();
        if (generation != _generation || revision != _revision) return false;
        _tasks = stored;
        notifyListeners();
        return _deliver(id);
      });
    }
    return _deliver(id);
  }

  Future<bool> _deliver(String id) async {
    final task = byId(id);
    if (task == null || !_running.add(id)) return false;
    try {
      final session = await deliver(task);
      if (session == null) return false;
      // An edit can change the destination while a delivery is in flight.
      if (identical(byId(id), task)) {
        final updated = task.copyWith(session: session, lastRun: _clock());
        _tasks = [for (final t in _tasks) identical(t, task) ? updated : t];
        _revision++;
        notifyListeners();
        await _write(_tasks);
      }
      return true;
    } on Object catch (error) {
      // Tried again on the next tick; the other tasks still run on this.
      debugPrint('Scheduled task $id: $error');
      return false;
    } finally {
      _running.remove(id);
    }
  }

  void _changed(String id, ScheduledTask? task) {
    _revision++;
    // Apply just this edit to disk, so a stale window cannot undo another
    // window's delivery or remove unrelated tasks.
    final path = _path;
    final write = path == null
        ? _write(_tasks)
        : withScheduleLock(path, () async {
            final stored = await _read();
            final index = stored.indexWhere((t) => t.id == id);
            if (task == null) {
              if (index >= 0) stored.removeAt(index);
            } else if (index < 0) {
              stored.add(task);
            } else {
              final last = stored[index].lastRun;
              stored[index] =
                  last != null &&
                      (task.lastRun == null || last.isAfter(task.lastRun!))
                  ? task.copyWith(lastRun: last)
                  : task;
            }
            await _write(stored);
          });
    unawaited(
      write.catchError((Object error) {
        debugPrint('Could not save scheduled tasks: $error');
      }),
    );
    notifyListeners();
  }

  /// Stops running them (the feature is turned off); [start] runs them
  /// again. One that is running goes on to its end.
  void stop() {
    _generation++;
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
