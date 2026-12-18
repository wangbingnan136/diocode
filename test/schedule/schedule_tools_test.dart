import 'package:baocode/schedule/schedule_tools.dart';
import 'package:baocode/schedule/scheduled_tasks.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 16, 14, 15); // a Wednesday

  ScheduledTask set(Map<String, Object?> input, {ScheduledTask? old}) =>
      ScheduleTools.taskFrom(input, old: old, session: 's1', now: now);

  test('a new one: daily at the time given, a new conversation each run', () {
    final task = set({'prompt': 'Check the mail\nthen sum up', 'at': '9:05'});
    expect(task.name, 'Check the mail');
    expect(task.repeat, TaskRepeat.daily);
    expect((task.hour, task.minute), (9, 5));
    expect(task.newChat, isTrue);
    expect(task.enabled, isTrue);
    expect(task.session, 's1');
    expect(task.next, DateTime(2026, 12, 17, 9, 5));
  });

  test('a change keeps what it leaves out', () {
    final old = set({'prompt': 'p', 'name': 'n', 'at': '12:00'});
    final paused = set({'id': old.id, 'enabled': false}, old: old);
    expect(paused.id, old.id);
    expect((paused.name, paused.prompt, paused.hour), ('n', 'p', 12));
    expect(paused.enabled, isFalse);
    expect(paused.next, isNull);
  });

  test('what does not make a task', () {
    expect(() => set({'at': '09:00'}), throwsArgumentError);
    expect(() => set({'prompt': 'p', 'at': '25:00'}), throwsArgumentError);
    expect(() => set({'prompt': 'p', 'repeat': 'yearly'}), throwsArgumentError);
    expect(() => set({'prompt': 'p', 'repeat': 'weekly'}), throwsArgumentError);
    expect(
      set({
        'prompt': 'p',
        'repeat': 'weekly',
        'days': [5, 1],
        'at': '08:00',
      }).days,
      {1, 5},
    );
  });

  test('a line for the agent', () {
    final task = set({'prompt': 'p', 'name': 'Mail', 'at': '09:00'});
    expect(
      ScheduleTools.lineOf(task, (_) => 'Inbox'),
      '${task.id} | Mail | daily 09:00 | next 2026-12-17 09:00 | '
      'conversation s1 (Inbox), a new one each run\n  prompt: p',
    );
    expect(
      ScheduleTools.lineOf(task.copyWith(enabled: false), (_) => null),
      contains('| paused | conversation s1 (gone)'),
    );
  });
}
