import 'dart:async';

import 'package:baocode/chat/chat_models.dart';
import 'package:baocode/chat/chat_session.dart';
import 'package:baocode/chat/stop_confirmation.dart';
import 'package:baocode/kernel/agent_kernel.dart';
import 'package:baocode/kernel/kernel_event.dart';
import 'package:baocode/kernel/kernel_types.dart';
import 'package:baocode/l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBackgroundKernel implements AgentKernel, RunsBackgroundTasks {
  _FakeBackgroundKernel({required this.interruptStopsBackgroundTasks});

  final StreamController<KernelEvent> _events = StreamController.broadcast();
  int _seq = 0;
  int cancelCalls = 0;

  @override
  final bool interruptStopsBackgroundTasks;

  void emit(KernelEvent event) => _events.add(event);

  void startRunningTask() {
    emit(
      TasksReported(++_seq, [
        KernelTask(
          id: 'bg-1',
          description: 'Start server as daemon',
          kind: KernelTaskKind.command,
          status: CommandStatus.running,
          startedAt: DateTime(2026),
          background: true,
        ),
      ]),
    );
  }

  @override
  late final KernelDescriptor descriptor = KernelDescriptor(
    id: 'test',
    label: 'Test',
    icon: Icons.terminal,
    description: 'Test kernel',
    create: (_) => this,
  );

  @override
  Stream<KernelEvent> get events => _events.stream;

  @override
  KernelHealth get health => KernelHealth.ready;

  @override
  String? get sessionId => 's1';

  @override
  void send(KernelTurn turn) => emit(TurnStarted(++_seq, turn.id));

  @override
  void answer(String requestId, InteractionAnswer answer) {}

  @override
  void cancel() {
    cancelCalls++;
  }

  @override
  void restart() {}

  @override
  void prepare() {}

  @override
  void release() {}

  bool accepts = true;
  int stopCalls = 0;

  @override
  Future<bool> stopTask(String taskId) async {
    stopCalls++;
    return accepts;
  }

  @override
  void moveToBackground(String toolUseId) {}

  @override
  Future<void> get stopped => Future.value();

  @override
  void dispose() {
    unawaited(_events.close());
  }
}

Widget _app() => const MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: Locale('en'),
  home: SizedBox(),
);

void main() {
  testWidgets(
    'stop waits for the task, permits retry, and clears on a final report',
    (tester) async {
      final kernel = _FakeBackgroundKernel(interruptStopsBackgroundTasks: true);
      final session = ChatSession(
        kernel: kernel.descriptor,
        kernels: [kernel.descriptor],
        historyCount: 0,
      );
      addTearDown(session.dispose);
      kernel.startRunningTask();
      await tester.pump();
      final task = session.tasks!.single;
      session.stopTask(task);
      session.stopTask(task);
      await tester.pump();
      expect(kernel.stopCalls, 1);
      expect(session.tasks!.single.stopState, TaskStopState.stopping);
      expect(session.terminalTasks.single.stoppable, isFalse);
      kernel.startRunningTask();
      await tester.pump(const Duration(seconds: 21));
      expect(session.tasks!.single.stopState, TaskStopState.unconfirmed);
      expect(session.canStopTask(task), isTrue);
      kernel.accepts = false;
      session.stopTask(task);
      await tester.pump();
      expect(session.tasks!.single.stopState, TaskStopState.unconfirmed);
      kernel.accepts = true;
      session.stopTask(task);
      kernel.emit(
        TasksReported(++kernel._seq, [
          task.copyWith(status: CommandStatus.succeeded),
        ]),
      );
      await tester.pump();
      expect(session.tasks, isEmpty);
      expect(session.terminalTasks.single.stopState, isNull);
      expect(session.canStopTask(task), isFalse);
      expect(kernel.stopCalls, 3);
    },
  );

  testWidgets(
    'built-in core stops immediately without confirmation when background '
    'tasks are running',
    (tester) async {
      final kernel = _FakeBackgroundKernel(
        interruptStopsBackgroundTasks: false,
      );
      final session = ChatSession(
        kernel: kernel.descriptor,
        kernels: [kernel.descriptor],
        historyCount: 0,
      );
      addTearDown(session.dispose);
      kernel.startRunningTask();
      await tester.pump();
      expect(session.tasks, hasLength(1));
      expect(session.stopEndsBackgroundTasks, isFalse);

      await tester.pumpWidget(_app());
      final context = tester.element(find.byType(SizedBox));

      await stopTurn(context, session);
      await tester.pumpAndSettle();

      expect(find.text('Stop the agent?'), findsNothing);
      expect(kernel.cancelCalls, 1);
    },
  );

  testWidgets(
    'asks before stopping when interrupting also ends background tasks',
    (tester) async {
      final kernel = _FakeBackgroundKernel(interruptStopsBackgroundTasks: true);
      final session = ChatSession(
        kernel: kernel.descriptor,
        kernels: [kernel.descriptor],
        historyCount: 0,
      );
      addTearDown(session.dispose);
      kernel.startRunningTask();
      await tester.pump();
      expect(session.tasks, hasLength(1));
      expect(session.stopEndsBackgroundTasks, isTrue);

      await tester.pumpWidget(_app());
      final context = tester.element(find.byType(SizedBox));

      final first = stopTurn(context, session);
      await tester.pumpAndSettle();
      expect(find.text('Stop the agent?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await first;
      expect(kernel.cancelCalls, 0);

      final second = stopTurn(context, session);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop'));
      await tester.pumpAndSettle();
      await second;
      expect(kernel.cancelCalls, 1);
    },
  );
}
