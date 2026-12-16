import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat/widgets/hover_builder.dart';
import '../ide/ide_button.dart';
import '../ide/ide_dialog.dart';
import '../ide/ide_menu.dart';
import '../ide/ide_modal.dart';
import '../ide/ide_switch.dart';
import '../l10n/l10n.dart';
import '../settings/pages/settings_dropdown.dart';
import '../theme/app_theme.dart';
import '../theme/codicons.dart';
import '../workspace/islands.dart';
import '../workspace/session_tools.dart';
import '../workspace/workspace.dart';
import 'scheduled_tasks.dart';

/// The scheduled tasks, in place of the conversations (as the stashes
/// are): on, then paused; a click opens a task's conversation.
class ScheduledTasksView extends StatefulWidget {
  const ScheduledTasksView({
    super.key,
    required this.tasks,
    required this.workspace,
    required this.onOpen,
    this.island,
  });

  final ScheduledTasks tasks;
  final Workspace workspace;
  final ValueChanged<AgentThread> onOpen;
  final Color? island;

  @override
  State<ScheduledTasksView> createState() => _ScheduledTasksViewState();
}

class _ScheduledTasksViewState extends State<ScheduledTasksView> {
  bool _pausedOpen = false;

  Future<void> _edit([ScheduledTask? task]) => showIdeModal<void>(
    context,
    builder: (_) => _TaskEditor(
      task: task,
      workspace: widget.workspace,
      onSave: widget.tasks.save,
    ),
  );

  Future<void> _delete(ScheduledTask task) async {
    final l10n = context.l10n;
    final choice = await showIdeDialog(
      context,
      message: l10n.scheduleDeleteConfirm(task.name),
      buttons: [l10n.commonDelete],
    );
    if (choice == 0) widget.tasks.remove(task.id);
  }

  void _menu(ScheduledTask task, Rect anchor) {
    final l10n = context.l10n;
    unawaited(
      showIdeMenu(
        context,
        anchor: anchor,
        alignRight: true,
        entries: [
          IdeMenuAction(
            task.enabled ? l10n.schedulePause : l10n.scheduleResume,
            icon: Icon(
              task.enabled ? Codicons.debugPause : Codicons.debugContinue,
            ),
            onSelected: () => widget.tasks.setEnabled(task.id, !task.enabled),
          ),
          IdeMenuAction(
            l10n.scheduleRunNow,
            icon: const Icon(Codicons.refresh),
            onSelected: () => unawaited(widget.tasks.run(task.id)),
          ),
          IdeMenuAction(
            l10n.scheduleEdit,
            icon: const Icon(Codicons.edit),
            onSelected: () => unawaited(_edit(task)),
          ),
          const IdeMenuSeparator(),
          IdeMenuAction(
            l10n.commonDelete,
            icon: const Icon(Codicons.trash),
            onSelected: () => unawaited(_delete(task)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final body = ListenableBuilder(
      listenable: Listenable.merge([widget.tasks, widget.workspace]),
      builder: (context, _) {
        final tasks = widget.tasks.tasks;
        final on = [
          for (final t in tasks)
            if (t.enabled) t,
        ];
        final paused = [
          for (final t in tasks)
            if (!t.enabled) t,
        ];
        return ListView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.scheduleTitle,
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IdeButton(
                  label: l10n.scheduleNew,
                  icon: Codicons.add,
                  onPressed: () => unawaited(_edit()),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (tasks.isEmpty)
              Text(
                l10n.scheduleEmpty,
                style: TextStyle(color: AppColors.textFaint, fontSize: 13),
              ),
            if (on.isNotEmpty) _GroupLabel(l10n.scheduleOnGroup),
            for (final task in on) _row(task),
            if (paused.isNotEmpty) ...[
              const SizedBox(height: 8),
              _GroupLabel(
                l10n.schedulePausedGroup,
                open: _pausedOpen,
                onTap: () => setState(() => _pausedOpen = !_pausedOpen),
              ),
              if (_pausedOpen)
                for (final task in paused) _row(task),
            ],
          ],
        );
      },
    );
    final page = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: body,
      ),
    );
    return switch (widget.island) {
      final color? => Island(color: color, child: page),
      null => page,
    };
  }

  Widget _row(ScheduledTask task) {
    final thread = SessionTools.threadOf(widget.workspace, task.session);
    return _TaskRow(
      task: task,
      gone: thread == null,
      onTap: thread == null ? null : () => widget.onOpen(thread),
      onMenu: (anchor) => _menu(task, anchor),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.label, {this.open, this.onTap});

  final String label;

  /// Folded or not, for one that folds.
  final bool? open;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: MouseRegion(
      cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        child: Row(
          children: [
            Text(
              label,
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
            if (open case final open?)
              Icon(
                open ? Codicons.chevronDown : Codicons.chevronRight,
                size: 14,
                color: AppColors.textMuted,
              ),
          ],
        ),
      ),
    ),
  );
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.task,
    required this.gone,
    required this.onTap,
    required this.onMenu,
  });

  final ScheduledTask task;
  final bool gone;
  final VoidCallback? onTap;
  final ValueChanged<Rect> onMenu;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final often = repeatLabel(l10n, task);
    final subtitle = gone
        ? l10n.scheduleConversationGone
        : switch (task.next) {
            final next? => '${whenLabel(l10n, next, DateTime.now())} · $often',
            null => often,
          };
    return HoverBuilder(
      cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      builder: (context, hovered) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 7, 4, 7),
          decoration: BoxDecoration(
            color: hovered ? AppColors.hover : null,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppColors.text, fontSize: 13),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: gone ? AppColors.caution : AppColors.textFaint,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Opacity(
                opacity: hovered ? 1 : 0,
                child: Builder(
                  builder: (context) => GestureDetector(
                    onTap: () {
                      final box = context.findRenderObject()! as RenderBox;
                      onMenu(box.localToGlobal(Offset.zero) & box.size);
                    },
                    child: Tooltip(
                      message: l10n.scheduleMore,
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Icon(
                          Codicons.ellipsis,
                          size: 16,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

String _time(int hour, int minute) => '${_two(hour)}:${_two(minute)}';

/// How often [task] runs: "Every 6 hours", "Weekdays at 09:00".
String repeatLabel(AppLocalizations l10n, ScheduledTask task) {
  final at = _time(task.hour, task.minute);
  return switch (task.repeat) {
    TaskRepeat.minutes => l10n.scheduleEveryMinutes(task.every),
    TaskRepeat.hourly => l10n.scheduleEveryHours(task.every),
    TaskRepeat.daily => l10n.scheduleDailyAt(at),
    TaskRepeat.weekdays => l10n.scheduleWeekdaysAt(at),
    TaskRepeat.weekly => l10n.scheduleWeeklyAt(
      [
        for (final day in task.days.toList()..sort())
          l10n.scheduleWeekdayNames.split(',')[day - 1],
      ].join(l10n.scheduleDaySeparator),
      at,
    ),
  };
}

/// [at] as of [now]: "Today 14:00", "Tomorrow 02:00", "12/20 09:00".
String whenLabel(AppLocalizations l10n, DateTime at, DateTime now) {
  final time = _time(at.hour, at.minute);
  // Rounded: a day across a change of clocks is 23 or 25 hours.
  final days =
      (DateTime(
                at.year,
                at.month,
                at.day,
              ).difference(DateTime(now.year, now.month, now.day)).inHours /
              24)
          .round();
  return switch (days) {
    0 => l10n.scheduleToday(time),
    1 => l10n.scheduleTomorrow(time),
    _ => l10n.scheduleOnDate(at.month, at.day, time),
  };
}

/// Makes a task or changes one: its prompt, schedule and conversation.
class _TaskEditor extends StatefulWidget {
  const _TaskEditor({
    required this.task,
    required this.workspace,
    required this.onSave,
  });

  final ScheduledTask? task;
  final Workspace workspace;
  final ValueChanged<ScheduledTask> onSave;

  @override
  State<_TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends State<_TaskEditor> {
  late final ScheduledTask? _old = widget.task;
  late final _name = TextEditingController(text: _old?.name ?? '');
  late final _prompt = TextEditingController(text: _old?.prompt ?? '');
  late final _every = TextEditingController(text: '${_old?.every ?? 1}');
  late final _minute = TextEditingController(
    text: '${_old?.repeat == TaskRepeat.hourly ? _old!.minute : 0}',
  );
  late final _at = TextEditingController(
    text: _old == null ? '09:00' : _time(_old.hour, _old.minute),
  );
  late TaskRepeat _repeat = _old?.repeat ?? TaskRepeat.daily;
  late Set<int> _days = {...?_old?.days};
  late bool _newChat = _old?.newChat ?? false;
  late AgentThread? _thread = switch (_old) {
    final old? => SessionTools.threadOf(widget.workspace, old.session),
    null =>
      _threads.contains(widget.workspace.current)
          ? widget.workspace.current
          : null,
  };

  /// The conversations it can run in: the latest first.
  late final List<AgentThread> _threads = () {
    final threads = [
      for (final t in widget.workspace.threads)
        // A new thread's temporary id is lost on restart.
        if (t.id != null) t,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return threads;
  }();

  @override
  void initState() {
    super.initState();
    if (_days.isEmpty) _days = {DateTime.now().weekday};
    for (final c in [_prompt, _every, _minute, _at]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _prompt, _every, _minute, _at]) {
      c.dispose();
    }
    super.dispose();
  }

  int? get _everyValue => switch (int.tryParse(_every.text)) {
    final n? when n >= 1 && (_repeat != TaskRepeat.hourly || n <= 24) => n,
    _ => null,
  };

  int? get _minuteValue => switch (int.tryParse(_minute.text)) {
    final n? when n >= 0 && n < 60 => n,
    _ => null,
  };

  (int, int)? get _timeValue {
    final parts = _at.text.trim().split(':');
    if (parts.length != 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return (h, m);
  }

  /// The task as filled in; null while something is missing or wrong.
  ScheduledTask? get _task {
    final prompt = _prompt.text.trim();
    final thread = _thread;
    if (prompt.isEmpty || thread == null || thread.id == null) return null;
    var every = 1, hour = 9, minute = 0;
    switch (_repeat) {
      case TaskRepeat.minutes:
        every = _everyValue ?? 0;
        if (every < 1) return null;
      case TaskRepeat.hourly:
        every = _everyValue ?? 0;
        minute = _minuteValue ?? -1;
        if (every < 1 || minute < 0) return null;
      case TaskRepeat.daily || TaskRepeat.weekdays || TaskRepeat.weekly:
        final time = _timeValue;
        if (time == null) return null;
        if (_repeat == TaskRepeat.weekly && _days.isEmpty) return null;
        (hour, minute) = time;
    }
    final name = _name.text.trim();
    final firstLine = prompt.split('\n').first.trim();
    return ScheduledTask(
      id: _old?.id ?? DateTime.now().microsecondsSinceEpoch.toRadixString(36),
      name: name.isNotEmpty
          ? name
          : firstLine.length > 40
          ? '${firstLine.substring(0, 40)}…'
          : firstLine,
      prompt: prompt,
      session: SessionTools.idOf(thread),
      repeat: _repeat,
      every: every,
      hour: hour,
      minute: minute,
      days: _days,
      enabled: _old?.enabled ?? true,
      newChat: _newChat,
      since: DateTime.now(),
      lastRun: _old?.lastRun,
    );
  }

  String _repeatName(AppLocalizations l10n, TaskRepeat repeat) =>
      switch (repeat) {
        TaskRepeat.minutes => l10n.scheduleRepeatMinutes,
        TaskRepeat.hourly => l10n.scheduleRepeatHourly,
        TaskRepeat.daily => l10n.scheduleRepeatDaily,
        TaskRepeat.weekdays => l10n.scheduleRepeatWeekdays,
        TaskRepeat.weekly => l10n.scheduleRepeatWeekly,
      };

  String _threadName(AgentThread thread) =>
      '${thread.title} · ${thread.project.name}';

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final task = _task;
    final thread = _thread;
    final names = l10n.scheduleWeekdayNames.split(',');
    return IdeModal(
      width: 560,
      maxWidth: 560,
      island: true,
      title: _old == null ? l10n.scheduleNew : l10n.scheduleEditTitle,
      bodyPadding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      actions: [
        IdeButton(
          label: l10n.commonCancel,
          secondary: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
        IdeButton(
          label: l10n.commonSave,
          onPressed: task == null
              ? null
              : () {
                  widget.onSave(task);
                  Navigator.of(context).pop();
                },
        ),
      ],
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            IdeModalIslandCard(
              child: TextField(
                controller: _prompt,
                autofocus: _old == null,
                minLines: 5,
                maxLines: 10,
                style: TextStyle(color: AppColors.text, fontSize: 13),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: l10n.schedulePromptHint,
                  hintStyle: TextStyle(color: AppColors.textFaint),
                  contentPadding: const EdgeInsets.all(14),
                ),
              ),
            ),
            const SizedBox(height: 10),
            IdeModalIslandCard(
              child: Column(
                children: _divided([
                  _Row(
                    label: l10n.scheduleName,
                    child: _Field(
                      controller: _name,
                      width: 260,
                      hint: l10n.scheduleNameHint,
                    ),
                  ),
                  _Row(
                    label: l10n.scheduleRepeat,
                    child: SettingsDropdown(
                      current: _repeatName(l10n, _repeat),
                      semanticLabel: l10n.scheduleRepeat,
                      entries: () => [
                        for (final repeat in TaskRepeat.values)
                          IdeMenuAction(
                            _repeatName(l10n, repeat),
                            checked: repeat == _repeat,
                            onSelected: () => setState(() => _repeat = repeat),
                          ),
                      ],
                    ),
                  ),
                  if (_repeat case TaskRepeat.minutes || TaskRepeat.hourly)
                    _Row(
                      label: _repeat == TaskRepeat.minutes
                          ? l10n.scheduleEveryMinutesField
                          : l10n.scheduleEveryHoursField,
                      child: _Field(
                        controller: _every,
                        width: 64,
                        digits: true,
                        error: _everyValue == null,
                      ),
                    ),
                  if (_repeat == TaskRepeat.hourly)
                    _Row(
                      label: l10n.scheduleAtMinute,
                      child: _Field(
                        controller: _minute,
                        width: 64,
                        digits: true,
                        error: _minuteValue == null,
                      ),
                    ),
                  if (_repeat == TaskRepeat.weekly)
                    _Row(
                      label: l10n.scheduleDays,
                      child: Wrap(
                        spacing: 4,
                        children: [
                          for (var day = 1; day <= 7; day++)
                            _DayChip(
                              label: names[day - 1],
                              on: _days.contains(day),
                              onTap: () => setState(() {
                                _days = _days.contains(day)
                                    ? ({..._days}..remove(day))
                                    : {..._days, day};
                              }),
                            ),
                        ],
                      ),
                    ),
                  if (_repeat
                      case TaskRepeat.daily ||
                          TaskRepeat.weekdays ||
                          TaskRepeat.weekly)
                    _Row(
                      label: l10n.scheduleTime,
                      child: _Field(
                        controller: _at,
                        width: 80,
                        hint: '09:00',
                        error: _timeValue == null,
                      ),
                    ),
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
              child: Text(
                l10n.scheduleAdvanced,
                style: TextStyle(color: AppColors.textMuted, fontSize: 12),
              ),
            ),
            IdeModalIslandCard(
              child: Column(
                children: _divided([
                  _Row(
                    label: l10n.scheduleNewChat,
                    child: IdeSwitch(
                      value: _newChat,
                      semanticLabel: l10n.scheduleNewChat,
                      onChanged: (on) => setState(() => _newChat = on),
                    ),
                  ),
                  _Row(
                    label: l10n.scheduleRunsIn,
                    child: _threads.isEmpty && thread == null
                        ? Text(
                            l10n.scheduleNoConversations,
                            style: TextStyle(
                              color: AppColors.textFaint,
                              fontSize: 13,
                            ),
                          )
                        : SettingsDropdown(
                            current: thread == null
                                ? (_old == null
                                      ? l10n.paletteHintSelect
                                      : l10n.scheduleConversationGone)
                                : _threadName(thread),
                            semanticLabel: l10n.scheduleRunsIn,
                            width: 320,
                            entries: () => [
                              for (final t in _threads)
                                IdeMenuAction(
                                  _threadName(t),
                                  checked: identical(t, thread),
                                  onSelected: () => setState(() => _thread = t),
                                ),
                            ],
                          ),
                  ),
                ]),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  static List<Widget> _divided(List<Widget> rows) => [
    for (var i = 0; i < rows.length; i++) ...[
      if (i > 0)
        Divider(height: 1, thickness: 1, indent: 14, color: AppColors.border),
      rows[i],
    ],
  ];
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 44),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(
        children: [
          Text(label, style: TextStyle(color: AppColors.text, fontSize: 13)),
          const SizedBox(width: 16),
          const Spacer(),
          child,
        ],
      ),
    ),
  );
}

class _Field extends StatelessWidget {
  const _Field({
    required this.controller,
    required this.width,
    this.hint,
    this.digits = false,
    this.error = false,
  });

  final TextEditingController controller;
  final double width;
  final String? hint;
  final bool digits;
  final bool error;

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(5),
      borderSide: BorderSide(color: color),
    );
    return SizedBox(
      width: width,
      child: TextField(
        controller: controller,
        textAlign: digits ? TextAlign.right : TextAlign.start,
        keyboardType: digits ? TextInputType.number : null,
        inputFormatters: digits
            ? [FilteringTextInputFormatter.digitsOnly]
            : null,
        style: TextStyle(color: AppColors.text, fontSize: 13),
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: TextStyle(color: AppColors.textFaint),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 6,
          ),
          enabledBorder: border(
            error ? AppColors.removed : AppColors.borderStrong,
          ),
          focusedBorder: border(error ? AppColors.removed : AppColors.accent),
        ),
      ),
    );
  }
}

class _DayChip extends StatelessWidget {
  const _DayChip({required this.label, required this.on, required this.onTap});

  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: on,
    label: label,
    child: GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: on ? AppColors.accent : null,
            border: Border.all(
              color: on ? AppColors.accent : AppColors.borderStrong,
            ),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: on ? Colors.white : AppColors.text,
              fontSize: 12,
            ),
          ),
        ),
      ),
    ),
  );
}
