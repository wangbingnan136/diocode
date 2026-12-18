import 'package:flutter/foundation.dart' show visibleForTesting;

import '../kernel/claude_code/claude_sdk_tools.dart';
import '../workspace/session_tools.dart';
import '../workspace/workspace.dart';
import 'scheduled_tasks.dart';

/// The agents' tools for the user's scheduled tasks (the sidebar's, kept by
/// [ScheduledTasks]): `mcp__baocode__schedule_list`, `schedule_set` and
/// `schedule_remove`, so a task an agent sets up shows where the user
/// manages theirs, rather than in CronCreate's file no page shows.
abstract final class ScheduleTools {
  static const _feature = 'schedule';

  static const _instructions =
      "A prompt the user wants run on a schedule that lasts (every day, "
      'every Monday, every few hours, "from now on"): set it with '
      "schedule_set, not CronCreate, so it shows in BaoCode's Scheduled "
      'tasks, where they see, pause and edit it. It runs while BaoCode is '
      'open (one missed while closed runs once when it opens), each run in '
      'a new conversation of the bound one\'s project unless new_chat is '
      'false. CronCreate is only for checks within this conversation.';

  /// Takes the tools back (the feature is turned off); [start] gives them
  /// again.
  static void stop() {
    ClaudeSdkTools.instruct(_feature, null);
    for (final name in const [
      'schedule_list',
      'schedule_set',
      'schedule_remove',
    ]) {
      ClaudeSdkTools.unregister(name);
    }
  }

  static void start(ScheduledTasks tasks, Workspace workspace) {
    String? titleOf(String id) => SessionTools.threadOf(workspace, id)?.title;
    ClaudeSdkTools.instruct(_feature, _instructions);
    ClaudeSdkTools.register(
      ClaudeSdkTool(
        name: 'schedule_list',
        description:
            "Lists the user's scheduled tasks in BaoCode (the sidebar's "
            'Scheduled tasks): id | name | when | next run or paused | the '
            'conversation it is bound to, and its prompt.',
        inputSchema: const {'type': 'object', 'properties': {}},
        summary: (_, _) => 'scheduled tasks',
        run: (_, _) async => tasks.tasks.isEmpty
            ? 'None.'
            : [for (final t in tasks.tasks) lineOf(t, titleOf)].join('\n'),
      ),
    );
    ClaudeSdkTools.register(
      ClaudeSdkTool(
        name: 'schedule_set',
        description:
            'Adds a scheduled task to BaoCode (shown in the sidebar\'s '
            'Scheduled tasks), or with `id` changes one: its prompt is sent '
            'on schedule, as the user\'s request, to the conversation it is '
            'bound to (this one unless `session` names another), or to a new '
            'conversation of that one\'s project each run. Left out on a '
            'change, a field keeps its value.',
        inputSchema: _schema,
        summary: (input, _) => '${input['name'] ?? input['id'] ?? 'task'}',
        run: (input, call) async {
          final old = switch (input['id']) {
            final String id when id.trim().isNotEmpty =>
              tasks.byId(id.trim()) ??
                  (throw ArgumentError(
                    'No task ${id.trim()}. List them with schedule_list.',
                  )),
            _ => null,
          };
          final session = switch (input['session']) {
            final String id when id.trim().isNotEmpty => id.trim(),
            _ => old?.session ?? call.sessionId,
          };
          if (session == null || titleOf(session) == null) {
            throw ArgumentError(
              'No conversation ${session ?? ''} to bind it to: give '
              '`session`, an id as session_list gives it.',
            );
          }
          final task = taskFrom(
            input,
            old: old,
            session: session,
            now: DateTime.now(),
          );
          tasks.save(task);
          return 'Set: ${lineOf(task, titleOf)}';
        },
      ),
    );
    ClaudeSdkTools.register(
      ClaudeSdkTool(
        name: 'schedule_remove',
        description: 'Deletes one of the user\'s scheduled tasks in BaoCode.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'id': {
              'type': 'string',
              'description': 'As schedule_list gives it.',
            },
          },
          'required': ['id'],
        },
        summary: (input, _) => '${input['id'] ?? ''}',
        run: (input, _) async {
          final id = '${input['id'] ?? ''}'.trim();
          final task =
              tasks.byId(id) ??
              (throw ArgumentError(
                'No task $id. List them with schedule_list.',
              ));
          tasks.remove(id);
          return 'Removed: ${task.name}';
        },
      ),
    );
  }

  static const _schema = <String, Object?>{
    'type': 'object',
    'properties': {
      'id': {
        'type': 'string',
        'description':
            'The task to change, as schedule_list gives it; '
            'left out, a new one.',
      },
      'name': {
        'type': 'string',
        'description': 'Its title; left out, the prompt\'s first line.',
      },
      'prompt': {
        'type': 'string',
        'description':
            'What is sent each run, whole: the run starts with '
            'nothing else to go by. Needed for a new one.',
      },
      'repeat': {
        'type': 'string',
        'enum': ['daily', 'weekdays', 'weekly', 'hourly', 'minutes'],
        'description':
            'daily (the default), weekdays (Monday to Friday), '
            'weekly (on `days`), hourly (every `every` hours at `minute`), '
            'minutes (every `every` minutes).',
      },
      'at': {
        'type': 'string',
        'description': '"HH:MM", local time, for daily, weekdays and weekly.',
      },
      'days': {
        'type': 'array',
        'items': {'type': 'integer'},
        'description': 'For weekly: 1 Monday … 7 Sunday.',
      },
      'every': {
        'type': 'integer',
        'description': 'For hourly (hours, from midnight) and minutes.',
      },
      'minute': {
        'type': 'integer',
        'description': 'For hourly: the minute past the hour.',
      },
      'session': {
        'type': 'string',
        'description':
            'The conversation it is bound to (its id, as '
            'session_list gives it); this one if left out.',
      },
      'new_chat': {
        'type': 'boolean',
        'description':
            'Each run in a new conversation of the bound one\'s '
            'project (the default), or false: in the bound one itself.',
      },
      'enabled': {
        'type': 'boolean',
        'description': 'false pauses it; true resumes it.',
      },
    },
  };

  /// The task [input] ([_schema]) sets, [old] changed or a new one, bound
  /// to [session]; throws [ArgumentError] for what does not make one.
  @visibleForTesting
  static ScheduledTask taskFrom(
    Map<String, Object?> input, {
    required ScheduledTask? old,
    required String session,
    required DateTime now,
  }) {
    int? whole(Object? raw) => raw is num ? raw.toInt() : null;
    String? text(Object? raw) =>
        raw is String && raw.trim().isNotEmpty ? raw.trim() : null;

    final prompt =
        text(input['prompt']) ??
        old?.prompt ??
        (throw ArgumentError('A new task needs its `prompt`.'));
    final repeat = switch (input['repeat']) {
      null => old?.repeat ?? TaskRepeat.daily,
      final raw =>
        TaskRepeat.values.asNameMap()['$raw'] ??
            (throw ArgumentError('No repeat "$raw".')),
    };
    var hour = old?.hour ?? 9;
    var minute = old?.minute ?? 0;
    if (text(input['at']) case final at?) {
      final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(at);
      final (h, m) = (
        int.tryParse(match?.group(1) ?? ''),
        int.tryParse(match?.group(2) ?? ''),
      );
      if (h == null || m == null || h > 23 || m > 59) {
        throw ArgumentError('`at` is "HH:MM", e.g. "09:30": not "$at".');
      }
      (hour, minute) = (h, m);
    }
    if (repeat == TaskRepeat.hourly) minute = whole(input['minute']) ?? minute;
    if (minute < 0 || minute > 59) {
      throw ArgumentError('`minute` is 0 to 59.');
    }
    final every = whole(input['every']) ?? old?.every ?? 1;
    if (every < 1) throw ArgumentError('`every` is 1 or more.');
    final days = switch (input['days']) {
      final List<Object?> days => {
        for (final day in days)
          if (whole(day) case final d? when d >= 1 && d <= 7) d,
      },
      _ => old?.days ?? const <int>{},
    };
    if (repeat == TaskRepeat.weekly && days.isEmpty) {
      throw ArgumentError('A weekly task needs `days`: 1 Monday … 7 Sunday.');
    }
    final firstLine = prompt.split('\n').first.trim();
    return ScheduledTask(
      id: old?.id ?? now.microsecondsSinceEpoch.toRadixString(36),
      name:
          text(input['name']) ??
          old?.name ??
          (firstLine.length > 40
              ? '${firstLine.substring(0, 40)}…'
              : firstLine),
      prompt: prompt,
      session: session,
      repeat: repeat,
      every: every,
      hour: hour,
      minute: minute,
      days: days.isEmpty ? const {DateTime.monday} : days,
      enabled: input['enabled'] is bool
          ? input['enabled']! as bool
          : old?.enabled ?? true,
      newChat: input['new_chat'] is bool
          ? input['new_chat']! as bool
          : old?.newChat ?? true,
      // As the page's editor does: a change counts from now.
      since: now,
      lastRun: old?.lastRun,
    );
  }

  /// [task] in a line for an agent, [titleOf] its conversation's title.
  @visibleForTesting
  static String lineOf(
    ScheduledTask task,
    String? Function(String session) titleOf,
  ) {
    String two(int n) => '$n'.padLeft(2, '0');
    String hm(DateTime t) => '${two(t.hour)}:${two(t.minute)}';
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final at = '${two(task.hour)}:${two(task.minute)}';
    final when = switch (task.repeat) {
      TaskRepeat.minutes => 'every ${task.every} min',
      TaskRepeat.hourly => 'every ${task.every} h at :${two(task.minute)}',
      TaskRepeat.daily => 'daily $at',
      TaskRepeat.weekdays => 'weekdays $at',
      TaskRepeat.weekly =>
        '${[for (final d in task.days.toList()..sort()) names[d - 1]].join(',')} $at',
    };
    final next = switch (task.next) {
      _ when !task.enabled => 'paused',
      final next? =>
        'next ${next.year}-${two(next.month)}-${two(next.day)} ${hm(next)}',
      null => 'never',
    };
    final title = titleOf(task.session);
    final prompt = task.prompt.length > 200
        ? '${task.prompt.substring(0, 200)}…'
        : task.prompt;
    return '${task.id} | ${task.name} | $when | $next | conversation '
        '${task.session}${title == null ? ' (gone)' : ' ($title)'}'
        '${task.newChat ? ', a new one each run' : ''}\n'
        '  prompt: ${prompt.replaceAll('\n', ' ')}';
  }
}
