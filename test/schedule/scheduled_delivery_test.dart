import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baocode/ide/ide_list.dart';
import 'package:baocode/kernel/agent_kernel.dart';
import 'package:baocode/kernel/kernel_event.dart';
import 'package:baocode/kernel/kernel_types.dart';
import 'package:baocode/main.dart';
import 'package:baocode/schedule/schedule_feature.dart';
import 'package:baocode/schedule/scheduled_delivery.dart';
import 'package:baocode/schedule/scheduled_tasks.dart';
import 'package:baocode/workbench_pages.dart';
import 'package:baocode/workspace/preference_store.dart';
import 'package:baocode/schedule/scheduled_tasks_view.dart';
import 'package:baocode/workspace/workspace.dart';

class _FakeKernel implements AgentKernel {
  _FakeKernel(this.descriptor, {this.sessionId});

  @override
  final KernelDescriptor descriptor;

  final _events = StreamController<KernelEvent>.broadcast();
  int _seq = 0;

  @override
  Stream<KernelEvent> get events => _events.stream;

  @override
  KernelHealth get health => const KernelHealth(KernelHealthStatus.ready);

  @override
  final String? sessionId;

  void emit(KernelEvent Function(int seq) build) {
    _events.add(build(++_seq));
  }

  @override
  void send(KernelTurn turn) {
    sent.add(turn);
  }

  final sent = <KernelTurn>[];

  @override
  void answer(String requestId, InteractionAnswer answer) {}

  @override
  void cancel() {}

  @override
  void restart() {}

  @override
  void prepare() {}

  @override
  void release() {}

  @override
  void dispose() {
    _events.close();
  }

  @override
  Future<void> get stopped => Future.value();
}

class _StaticCatalog implements SessionCatalog {
  _StaticCatalog(this.records);

  final List<SessionRecord> records;

  @override
  Future<List<ProjectRecord>> projects() async => [
    for (final path in {for (final record in records) record.cwd})
      ProjectRecord(
        path: path,
        sessions: [
          for (final record in records)
            if (record.cwd == path) record,
        ],
      ),
  ];

  @override
  Future<List<SessionRecord>> sessionsIn(String cwd) async => const [];

  @override
  Future<void> delete(String id) async {}
}

({Workspace workspace, Map<String, _FakeKernel> kernels}) _makeWorkspace(
  List<SessionRecord> records,
) {
  final kernels = <String, _FakeKernel>{};
  late final KernelDescriptor descriptor;
  descriptor = KernelDescriptor(
    id: 'fake',
    label: 'Fake',
    icon: Icons.bolt,
    description: '',
    catalog: _StaticCatalog(records),
    create: (context) {
      final id = context.resume?.id ?? 'new-${kernels.length}';
      return kernels[id] = _FakeKernel(descriptor, sessionId: id);
    },
  );
  return (workspace: Workspace(kernels: [descriptor]), kernels: kernels);
}

void main() {
  make() => _makeWorkspace([
    for (final id in ['alpha', 'beta'])
      SessionRecord(
        id: id,
        title: id,
        updatedAt: DateTime.now(),
        cwd: '/tmp/app',
      ),
  ]);
  final task = ScheduledTask(
    id: '1',
    name: 'Daily',
    prompt: 'test payload',
    session: 'beta',
    since: DateTime(2025),
  );
  test('delivers only to the bound conversation, skips unavailable and awaiting users', () async {
    final env = make();
    final ws = env.workspace;
    await ws.load();
    ws.select(ws.threads.firstWhere((t) => t.id == 'alpha'));
    expect(await deliverScheduledTask(ws, task, from: 'Timer'), 'beta');
    expect(env.kernels['beta']!.sent.single.text, task.prompt);
    expect(env.kernels['alpha']?.sent ?? [], isEmpty);
    expect(
      await deliverScheduledTask(
        ws,
        task.copyWith(session: 'missing'),
        from: 'Timer',
      ),
      isNull,
    );
    env.kernels['beta']!.emit(
      (seq) => InteractionRequested(
        seq,
        const ApprovalRequest(id: 'r', title: 'Pending', toolName: 'test'),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(await deliverScheduledTask(ws, task, from: 'Timer'), isNull);
    expect(env.kernels['beta']!.sent, hasLength(1));
  });
  test('new chat sends separately and keeps the original binding', () async {
    final env = make();
    final ws = env.workspace;
    await ws.load();
    final empty = ws.startAgent(
      ws.threads.firstWhere((t) => t.id == 'beta').project,
    );
    final initial = ws.threads.toSet();
    expect(empty.untouched, isTrue);
    expect(
      await deliverScheduledTask(
        ws,
        task.copyWith(newChat: true),
        from: 'Timer',
      ),
      'beta',
    );
    expect(env.kernels['beta']?.sent ?? [], isEmpty);
    final fresh = ws.threads.where((t) => !initial.contains(t)).single;
    expect(fresh.project, empty.project);
    expect(env.kernels[fresh.id]!.sent.single.text, task.prompt);
    expect(empty.untouched, isTrue);
  });
  testWidgets('open scheduler, create, save and restore a task', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final env = make();
    final ws = env.workspace;
    final store = MemoryPreferenceStore();
    final tasks = ScheduledTasks.current = ScheduledTasks(
      store: store,
      deliver: (t) async => t.session,
    );
    addTearDown(() => ScheduledTasks.current = null);
    WorkbenchPages.register(schedulePage(tasks));
    addTearDown(() => WorkbenchPages.unregister(schedulePageId));
    await tester.pumpWidget(BaoCodeApp(workspace: ws));
    await tester.runAsync(ws.load);
    ws.select(ws.threads.firstWhere((t) => t.id == 'beta'));
    await tester.pump();
    await tester.tap(find.text('Scheduled tasks').first);
    await tester.pump();
    expect(find.byType(ScheduledTasksView), findsOneWidget);
    final selected = find.ancestor(
      of: find.textContaining('beta'),
      matching: find.byType(IdeListRow),
    );
    expect(selected, findsOneWidget);
    expect(tester.widget<IdeListRow>(selected).selected, isFalse);
    await tester.tap(find.text('New task').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.enterText(find.byType(TextField).first, 'Check tests');
    await tester.pump();
    await tester.tap(find.text('Save').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tasks.tasks.single.session, 'beta');
    expect(tasks.tasks.single.prompt, 'Check tests');
    final restored = ScheduledTasks(
      store: store,
      deliver: (t) async => t.session,
    );
    await restored.load();
    expect(restored.tasks.single.toJson(), tasks.tasks.single.toJson());
  });
}
