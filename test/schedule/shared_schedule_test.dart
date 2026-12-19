import 'dart:io';

import 'package:baocode/schedule/scheduled_tasks.dart';
import 'package:baocode/workspace/preference_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'one due task is delivered once across two schedulers sharing one file',
    () async {
      final tmp = await Directory.systemTemp.createTemp(
        'diocode-instance-check-',
      );
      final file = '${tmp.path}/scheduled-tasks.json';
      final task = ScheduledTask(
        id: 't',
        name: 'demo',
        prompt: 'demo',
        session: 's1',
        repeat: TaskRepeat.daily,
        every: 1,
        hour: 9,
        minute: 0,
        days: {DateTime.monday},
        enabled: true,
        since: DateTime(2026, 12, 16, 14, 15),
      );
      await PreferenceStore.file(file).write({
        'tasks': [task.toJson()],
      });
      var now = DateTime(2026, 12, 17, 8, 59);
      final sent = <String>[];
      ScheduledTasks create(String id) => ScheduledTasks(
        store: PreferenceStore.file(file),
        clock: () => now,
        deliver: (task) async {
          sent.add('scheduler $id sent ${task.id}');
          return 's2';
        },
      );
      final first = create('A'), second = create('B');
      try {
        await first.start();
        await second.start();
        expect(sent, isEmpty);
        now = DateTime(2026, 12, 17, 9, 0, 10);
        await Future.wait([first.tick(), second.tick()]);
        await second.tick();
        expect(sent, hasLength(1));
        expect(second.byId('t')!.lastRun, now);
        // Adding another task from the other window preserves that run.
        first.save(
          ScheduledTask.fromJson({
            ...task.toJson(),
            'id': 'other',
            'enabled': false,
          })!,
        );
        await second.tick();
        expect(second.byId('other')!.enabled, false);
        expect(second.byId('t')!.lastRun, now);
        // The first process to deliver on the next day can be either one.
        now = now.add(const Duration(days: 1));
        await Future.wait([second.tick(), first.tick()]);
        expect(sent, hasLength(2));
        first.remove('t');
        await second.tick();
        expect(second.byId('t'), isNull);
        expect(second.byId('other'), isNotNull);
      } finally {
        first.dispose();
        second.dispose();
        await tmp.delete(recursive: true);
      }
    },
  );
}
