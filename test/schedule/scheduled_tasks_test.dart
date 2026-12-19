import 'dart:async';

import 'package:baocode/schedule/scheduled_tasks.dart';
import 'package:baocode/workspace/preference_store.dart';
import 'package:flutter_test/flutter_test.dart';

ScheduledTask _task({
  TaskRepeat repeat = TaskRepeat.daily,
  int every = 1,
  int hour = 9,
  int minute = 0,
  Set<int> days = const {DateTime.monday},
  bool enabled = true,
  DateTime? since,
  DateTime? lastRun,
}) => ScheduledTask(
  id: 't',
  name: 'Check mail',
  prompt: 'Check the mail',
  session: 's1',
  repeat: repeat,
  every: every,
  hour: hour,
  minute: minute,
  days: days,
  enabled: enabled,
  since: since ?? DateTime(2026, 12, 16, 14, 15), // a Wednesday
  lastRun: lastRun,
);

void main() {
  final wed1415 = DateTime(2026, 12, 16, 14, 15);

  group('nextAfter', () {
    test('every few minutes', () {
      expect(
        _task(repeat: TaskRepeat.minutes, every: 30).nextAfter(wed1415),
        DateTime(2026, 12, 16, 14, 45),
      );
    });

    test('hourly, on the hours that are a multiple of its step', () {
      final task = _task(repeat: TaskRepeat.hourly, every: 6, minute: 5);
      expect(task.nextAfter(wed1415), DateTime(2026, 12, 16, 18, 5));
      expect(
        task.nextAfter(DateTime(2026, 12, 16, 18, 5)),
        DateTime(2026, 12, 17, 0, 5),
      );
    });

    test('daily: today if still ahead, else tomorrow', () {
      expect(_task(hour: 20).nextAfter(wed1415), DateTime(2026, 12, 16, 20));
      expect(_task(hour: 9).nextAfter(wed1415), DateTime(2026, 12, 17, 9));
    });

    test('weekdays skip the weekend', () {
      final friday = DateTime(2026, 12, 18, 10);
      expect(
        _task(repeat: TaskRepeat.weekdays).nextAfter(friday),
        DateTime(2026, 12, 21, 9),
      );
    });

    test('weekly on its days, none without any', () {
      final task = _task(
        repeat: TaskRepeat.weekly,
        days: {DateTime.monday, DateTime.friday},
      );
      expect(task.nextAfter(wed1415), DateTime(2026, 12, 18, 9));
      expect(
        _task(repeat: TaskRepeat.weekly, days: {}).nextAfter(wed1415),
        isNull,
      );
    });
  });

  test('counts from the later of its last run and when it was set', () {
    final edited = _task(
      hour: 9,
      since: wed1415,
      lastRun: DateTime(2026, 12, 15, 9),
    );
    // Edited after the 9:00 of today: not run at once.
    expect(edited.next, DateTime(2026, 12, 17, 9));
    expect(_task(enabled: false).next, isNull);
  });

  test('keeps its fields through JSON', () {
    final task = _task(
      repeat: TaskRepeat.weekly,
      days: {1, 3},
      lastRun: wed1415,
    ).copyWith(newChat: true);
    final back = ScheduledTask.fromJson(task.toJson())!;
    expect(back.toJson(), task.toJson());
    expect(ScheduledTask.fromJson({'id': 1}), isNull);
  });

  group('ScheduledTasks', () {
    late DateTime now;
    late List<String> delivered;
    String? reply;

    ScheduledTasks make(PreferenceStore store) => ScheduledTasks(
      store: store,
      clock: () => now,
      deliver: (task) async {
        delivered.add(task.id);
        return reply;
      },
    );

    setUp(() {
      now = DateTime(2026, 12, 17, 9, 0, 10);
      delivered = [];
      reply = 's2';
    });

    test('stopping during startup prevents delivery until restarted', () async {
      final store = MemoryPreferenceStore({
        'tasks': [_task().toJson()],
      });
      final tasks = make(store);
      addTearDown(tasks.dispose);
      final starting = tasks.start();
      tasks.stop();
      await starting;
      expect(delivered, isEmpty);
      await tasks.start();
      expect(delivered, ['t']);
    });

    test(
      'stopping while delivering does not start the next due task',
      () async {
        final first = Completer<String?>();
        final tasks =
            ScheduledTasks(
                store: MemoryPreferenceStore(),
                clock: () => now,
                deliver: (task) {
                  delivered.add(task.id);
                  return first.future;
                },
              )
              ..save(_task())
              ..save(
                ScheduledTask.fromJson({..._task().toJson(), 'id': 'second'})!,
              );
        addTearDown(tasks.dispose);
        final tick = tasks.tick();
        tasks.stop();
        first.complete('s2');
        await tick;
        expect(delivered, ['t']);
        expect(tasks.byId('t')!.lastRun, now);
        expect(tasks.byId('second')!.lastRun, isNull);
      },
    );

    test('runs a due task once, keeping when and where', () async {
      final store = MemoryPreferenceStore();
      final tasks = make(store)..save(_task());
      await tasks.tick();
      await tasks.tick();
      expect(delivered, ['t']);
      expect(tasks.byId('t')!.lastRun, now);
      // The id its conversation goes by now.
      expect(tasks.byId('t')!.session, 's2');
      final reloaded = make(store);
      await reloaded.load();
      expect(reloaded.byId('t')!.lastRun, now);
    });

    test(
      'a paused task is skipped while a previous delivery is pending',
      () async {
        final first = Completer<String?>();
        final tasks =
            ScheduledTasks(
                store: MemoryPreferenceStore(),
                clock: () => now,
                deliver: (task) async {
                  delivered.add(task.id);
                  return task.id == 't' ? first.future : 's1';
                },
              )
              ..save(_task())
              ..save(
                ScheduledTask.fromJson({..._task().toJson(), 'id': 'second'})!,
              );
        final tick = tasks.tick();
        tasks.setEnabled('second', false);
        first.complete('s2');
        await tick;
        expect(delivered, ['t']);
        expect(tasks.byId('second')!.lastRun, isNull);
      },
    );

    test('a completed run cannot undo a newer conversation binding', () async {
      final tasks = make(MemoryPreferenceStore())..save(_task());
      final tick = tasks.tick();
      final edited = _task().copyWith(session: 'other', since: now);
      tasks.save(edited);
      await tick;
      expect(tasks.byId('t'), same(edited));
    });

    test('overlapping ticks cannot deliver the same task twice', () async {
      final tasks = make(MemoryPreferenceStore())..save(_task());
      await Future.wait([tasks.tick(), tasks.tick()]);
      expect(delivered, ['t']);
    });

    test('tries again while its conversation cannot take it', () async {
      reply = null;
      final tasks = make(MemoryPreferenceStore())..save(_task());
      await tasks.tick();
      expect(tasks.byId('t')!.lastRun, isNull);
      reply = 's1';
      await tasks.tick();
      expect(delivered, ['t', 't']);
      expect(tasks.byId('t')!.lastRun, now);
    });

    test('a paused task waits, and resumed counts from then', () async {
      final tasks = make(MemoryPreferenceStore())..save(_task(enabled: false));
      await tasks.tick();
      tasks.setEnabled('t', true);
      await tasks.tick();
      expect(delivered, isEmpty);
      expect(tasks.byId('t')!.next, DateTime(2026, 12, 18, 9));
    });
  });
}
