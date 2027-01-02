// /btw: a question asked in a conversation of its own beside another,
// copied from all of that one so far and told it was asked on the side;
// listed under it in the sidebar, a card in it where it was copied up to,
// shown in its place, and detached, deleted or kept with it. And /fork, a
// copy of its own, opened.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bao_markdown/bao_markdown.dart';
import 'package:baocode/chat/agent_view.dart';
import 'package:baocode/chat/aside_layers.dart';
import 'package:baocode/chat/chat_models.dart';
import 'package:baocode/chat/chat_screen.dart';
import 'package:baocode/chat/chat_session.dart';
import 'package:baocode/chat/composer/composer_controller.dart';
import 'package:baocode/chat/widgets/agent_step.dart';
import 'package:baocode/ide/ide_hover.dart';
import 'package:baocode/ide/ide_list.dart';
import 'package:baocode/kernel/agent_kernel.dart';
import 'package:baocode/kernel/claude_code/claude_code_kernel.dart';
import 'package:baocode/kernel/claude_code/claude_code_transport.dart';
import 'package:baocode/kernel/claude_code/mock_claude_code_transport.dart';
import 'package:baocode/kernel/kernel_event.dart';
import 'package:baocode/kernel/kernel_types.dart';
import 'package:baocode/l10n/l10n.dart';
import 'package:baocode/main.dart';
import 'package:baocode/sidebar/sidebar.dart';
import 'package:baocode/workspace/chat_drag.dart';
import 'package:baocode/workspace/chat_grid.dart';
import 'package:baocode/workspace/preference_store.dart';
import 'package:baocode/workspace/workspace.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _history = 'test/fixtures/claude_code/history.jsonl';

class _Catalog implements SessionCatalog {
  static final kept = SessionRecord(
    id: 'eafc328b-0000-4000-8000-000000000001',
    title: 'Write a.txt and read it back',
    updatedAt: DateTime(2026, 9, 27, 16),
    cwd: '/tmp/project',
    path: _history,
  );

  /// The copies made, kept as Claude Code keeps sessions: listed after.
  static final List<SessionRecord> forks = [];

  /// Where each copy ends: before the user's message of the id, or null
  /// for all of it.
  static final List<String?> cuts = [];

  static final List<String> deleted = [];

  @override
  Future<List<ProjectRecord>> projects() async => [
    ProjectRecord(path: '/tmp/project', sessions: [kept, ...forks]),
  ];

  @override
  Future<List<SessionRecord>> sessionsIn(String cwd) async => const [];

  @override
  Future<void> delete(String id) async => deleted.add(id);
}

/// What each CLI started was sent, the last started's last.
final List<List<Map<String, Object?>>> _sent = [];

/// The mock CLI, what it is sent recorded; resumed, it tells the id it
/// was resumed by, as Claude Code does (the mock has one of its own).
class _Recording implements ClaudeCodeTransport {
  _Recording(this._cli, String? resumed)
    : _sessionId = resumed ?? 'fresh-session-${++_freshCount}' {
    _sent.add(written);
  }

  static int _freshCount = 0;

  final ClaudeCodeTransport _cli;
  final String _sessionId;
  final List<Map<String, Object?>> written = [];

  @override
  Stream<Map<String, Object?>> get messages => _cli.messages.map(
    (message) => message.containsKey('session_id')
        ? {...message, 'session_id': _sessionId}
        : message,
  );

  @override
  void write(Map<String, Object?> message) {
    written.add(message);
    _cli.write(message);
  }

  @override
  void close() => _cli.close();

  @override
  Future<void> get exited => _cli.exited;
}

final KernelDescriptor _claude = KernelDescriptor(
  id: 'claude-code',
  label: 'Claude Code',
  icon: Icons.auto_awesome_rounded,
  description: '',
  catalog: _Catalog(),
  create: (context) => ClaudeCodeKernel(
    _claude,
    context,
    start: (launch) async =>
        _Recording(await MockClaudeCodeTransport.start(launch), launch.resume),
    readHistory: (session) async => [
      for (final line in File(session.path!).readAsLinesSync())
        if (line.isNotEmpty) (jsonDecode(line) as Map).cast<String, Object?>(),
    ],
    forkSession: (cwd, id, into, {before, title}) async {
      _Catalog.cuts.add(before);
      _Catalog.forks.add(
        SessionRecord(
          id: into,
          title: title ?? '',
          updatedAt: DateTime(2026, 9, 28),
          cwd: cwd,
          path: _history,
        ),
      );
      return _history;
    },
  ),
);

Future<Workspace> _pumpLoaded(
  WidgetTester tester, {
  PreferenceStore? preferences,
}) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final workspace = Workspace(kernels: [_claude], preferences: preferences);
  await tester.pumpWidget(BaoCodeApp(workspace: workspace));
  await tester.runAsync(workspace.load);
  await tester.pump();
  return workspace;
}

Finder _inSidebar(Finder finder) =>
    find.descendant(of: find.byType(Sidebar), matching: finder);

/// The kept conversation, shown and its history read.
Future<AgentThread> _showKept(WidgetTester tester, Workspace workspace) async {
  final kept = workspace.threads.firstWhere(
    (thread) => thread.record?.id == _Catalog.kept.id,
  );
  workspace.select(kept);
  for (var i = 0; i < 20 && kept.session.forkEndsAt == null; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
  return kept;
}

Future<AgentThread> _askBeside(
  WidgetTester tester,
  Workspace workspace,
  AgentThread from,
  String question,
) async {
  final aside = await tester.runAsync(
    () => workspace.askBeside(from, ComposerMessage(text: question)),
  );
  await tester.pump();
  return aside!;
}

/// Stops every agent, its timers run out.
Future<void> _stopAll(WidgetTester tester, Workspace workspace) async {
  for (final thread in workspace.threads) {
    if (thread.isOpen) thread.session.stop();
  }
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  tearDown(() {
    _Catalog.forks.clear();
    _Catalog.cuts.clear();
    _Catalog.deleted.clear();
    _sent.clear();
  });

  testWidgets('/btw asks in a copy of the conversation, told it is on the '
      'side; listed under it, a card in it where it was copied up to', (
    tester,
  ) async {
    final workspace = await _pumpLoaded(tester);
    final kept = await _showKept(tester, workspace);
    final endsAt = kept.session.forkEndsAt;
    expect(endsAt, isNotNull);

    final aside = await _askBeside(
      tester,
      workspace,
      kept,
      'Which file was it?\nThe one written.',
    );
    expect(workspace.parentOf(aside), same(kept));
    expect(workspace.asidesOf(kept), [same(aside)]);
    expect(workspace.asidesAt(kept).keys, [endsAt]);
    expect(aside.title, 'Which file was it?');
    // Its choices are its parent's; not shown: the parent still is.
    expect(workspace.current, same(kept));

    // Sent the question, with the note before it.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final user = _sent.last.lastWhere((message) => message['type'] == 'user');
    final content = (user['message']! as Map)['content']! as List;
    expect(
      content.map((block) => (block as Map)['text']),
      containsAllInOrder([
        Workspace.asideNote,
        'Which file was it?\nThe one written.',
      ]),
    );
    // After what it copied, read before it was asked; the note not shown.
    final asked = [
      for (var i = 0; i < aside.session.itemCount; i++)
        if (aside.session.itemAt(i) case UserMessageItem(:final text)) text,
    ];
    expect(asked.length, greaterThan(1));
    expect(asked.last, 'Which file was it?\nThe one written.');

    // Under it in the sidebar, once.
    await tester.pump();
    expect(_inSidebar(find.text('Which file was it?')), findsOneWidget);
    final parentRow = tester.getTopLeft(
      _inSidebar(find.text(kept.localizedTitle(englishLocalizations))),
    );
    final asideRow = tester.getTopLeft(
      _inSidebar(find.text('Which file was it?')),
    );
    expect(asideRow.dy, greaterThan(parentRow.dy));
    expect(asideRow.dx, greaterThan(parentRow.dx));

    // Its card in the conversation, a subagent's.
    expect(
      find.widgetWithText(AgentStep, 'Which file was it?'),
      findsOneWidget,
    );
    await _stopAll(tester, workspace);
  });

  testWidgets('an aside shows in place of its parent, the way back over '
      'it; nested asides indent dynamically and step back one level at a time', (
    tester,
  ) async {
    final workspace = await _pumpLoaded(tester);
    final kept = await _showKept(tester, workspace);
    final aside = await _askBeside(tester, workspace, kept, 'First aside');

    // From its card.
    await tester.tap(find.widgetWithText(AgentStep, 'First aside'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(workspace.current, same(aside));
    expect(workspace.grid.contains(aside), isTrue);
    expect(workspace.grid.contains(kept), isFalse);

    // Asked from the aside: nested directly under that aside, and deeper still.
    for (var i = 0; i < 20 && aside.session.forkEndsAt == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    final second = await _askBeside(tester, workspace, aside, 'Second aside');
    expect(workspace.parentOf(second), same(aside));
    expect(workspace.asidesOf(kept), [same(aside)]);
    expect(workspace.asidesOf(aside), [same(second)]);
    expect(workspace.asidesAt(aside), isNotEmpty);

    await tester.tap(find.widgetWithText(AgentStep, 'Second aside'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(workspace.current, same(second));

    for (var i = 0; i < 20 && second.session.forkEndsAt == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    final third = await _askBeside(tester, workspace, second, 'Third aside');
    expect(workspace.parentOf(third), same(second));
    await tester.pump();

    // Sidebar rows indent progressively by depth.
    final rootPos = tester.getTopLeft(
      _inSidebar(find.text(kept.localizedTitle(englishLocalizations))),
    );
    final firstPos = tester.getTopLeft(_inSidebar(find.text('First aside')));
    final secondPos = tester.getTopLeft(_inSidebar(find.text('Second aside')));
    final thirdPos = tester.getTopLeft(_inSidebar(find.text('Third aside')));
    expect(firstPos.dx, greaterThan(rootPos.dx));
    expect(secondPos.dx, greaterThan(firstPos.dx));
    expect(thirdPos.dx, greaterThan(secondPos.dx));

    // Back steps up one level at a time: second -> first -> root.
    await tester.tap(find.text('First aside').last);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(workspace.current, same(aside));

    final title = kept.localizedTitle(englishLocalizations);
    await tester.tap(find.text(title).last);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(workspace.current, same(kept));
    expect(workspace.grid.contains(kept), isTrue);
    expect(workspace.grid.contains(aside), isFalse);
    await _stopAll(tester, workspace);
  });

  testWidgets('Esc goes back from an aside, from its input while it has '
      'nothing typed', (tester) async {
    final workspace = await _pumpLoaded(tester);
    final kept = await _showKept(tester, workspace);
    final aside = await _askBeside(tester, workspace, kept, 'Esc aside');
    await _stopAll(tester, workspace);
    await tester.tap(find.widgetWithText(AgentStep, 'Esc aside'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(workspace.current, same(aside));

    // Something typed: the key is the input's.
    final editor = tester.widget<MarkdownEditor>(
      find.byType(MarkdownEditor).last,
    );
    final controller = editor.controller as ComposerController;
    void type(String text) => controller.replace(
      0,
      controller.length,
      text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    type('half a question');
    editor.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(workspace.current, same(aside));

    type('');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(workspace.current, same(kept));
    expect(workspace.grid.contains(kept), isTrue);
    await _stopAll(tester, workspace);
  });

  testWidgets('a conversation folds its asides in the sidebar, but the one '
      'shown; kept folded between runs', (tester) async {
    final store = MemoryPreferenceStore();
    var workspace = await _pumpLoaded(tester, preferences: store);
    final kept = await _showKept(tester, workspace);
    final first = await _askBeside(tester, workspace, kept, 'Folded first');
    await _askBeside(tester, workspace, kept, 'Folded second');
    await _stopAll(tester, workspace);
    final title = kept.localizedTitle(englishLocalizations);
    final parentRow = _inSidebar(
      find.ancestor(of: find.text(title), matching: find.byType(IdeListRow)),
    ).first;

    // Its arrow, hovered.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(parentRow));
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: parentRow,
        matching: find.byIcon(Icons.chevron_right_rounded),
      ),
    );
    await tester.pump();
    expect(workspace.asidesFolded(kept), isTrue);
    expect(_inSidebar(find.text('Folded first')), findsNothing);
    expect(_inSidebar(find.text('Folded second')), findsNothing);

    // The one shown is listed still.
    workspace.select(first);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(_inSidebar(find.text('Folded first')), findsOneWidget);
    expect(_inSidebar(find.text('Folded second')), findsNothing);
    await _stopAll(tester, workspace);

    // The next run, unfolded by its tag.
    await mouse.moveTo(const Offset(900, 450));
    await tester.pumpWidget(const SizedBox());
    workspace = await _pumpLoaded(tester, preferences: store);
    final again = workspace.threads.firstWhere(
      (thread) => thread.id == kept.id,
    );
    expect(workspace.asidesFolded(again), isTrue);
    await tester.tap(_inSidebar(find.text('2')));
    await tester.pump();
    expect(workspace.asidesFolded(again), isFalse);
    expect(_inSidebar(find.text('Folded second')), findsOneWidget);
    await _stopAll(tester, workspace);
  });

  testWidgets('detached, an aside is a conversation of its own; deleted, '
      'a parent takes its asides with it', (tester) async {
    final workspace = await _pumpLoaded(tester);
    final kept = await _showKept(tester, workspace);
    final detached = await _askBeside(tester, workspace, kept, 'Detached');
    final deleted = await _askBeside(tester, workspace, kept, 'Deleted');

    workspace.detach(detached);
    expect(workspace.parentOf(detached), isNull);
    expect(workspace.asidesOf(kept), [same(deleted)]);
    expect(workspace.asidesAt(kept).values.expand((a) => a), [same(deleted)]);

    // Shown, it gives way to its parent once archived.
    workspace.select(deleted);
    await tester.pump();
    workspace.setArchived(deleted, true);
    expect(workspace.current, same(kept));
    workspace.setArchived(deleted, false);

    workspace.delete(kept);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(workspace.threads, isNot(contains(deleted)));
    expect(workspace.threads, contains(detached));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    expect(_Catalog.deleted, containsAll([kept.id, deleted.id]));
    expect(_Catalog.deleted, isNot(contains(detached.id)));
    await _stopAll(tester, workspace);
    // Disposing the detached conversation can end an in-flight usage call.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 250));
  });

  testWidgets('asides are kept between runs, re-nesting previously flattened '
      'entries and cascading intermediate deletion across descendants', (
    tester,
  ) async {
    final store = MemoryPreferenceStore();
    var workspace = await _pumpLoaded(tester, preferences: store);
    final kept = await _showKept(tester, workspace);
    final at = kept.session.forkEndsAt;
    final aside = await _askBeside(tester, workspace, kept, 'Kept aside');
    for (var i = 0; i < 20 && aside.session.forkEndsAt == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    final deep = await _askBeside(tester, workspace, aside, 'Deep aside');
    final id = aside.id!;
    final deepId = deep.id!;
    await _stopAll(tester, workspace);

    // Simulate a legacy flattened entry where `parent` pointed to root while
    // `from` recorded the intermediate aside.
    final raw = Map<String, Object?>.of(await store.read());
    final sidebar = Map<String, Object?>.from(raw['sidebar']! as Map);
    final asides = Map<String, Object?>.from(sidebar['asides']! as Map);
    asides[deepId] = {
      ...Map<String, Object?>.from(asides[deepId]! as Map),
      'parent': _Catalog.kept.id,
      'from': id,
    };
    sidebar['asides'] = asides;
    raw['sidebar'] = sidebar;
    await store.write(raw);

    // The next run restores the true nesting under `from`.
    await tester.pumpWidget(const SizedBox());
    workspace = await _pumpLoaded(tester, preferences: store);
    AgentThread thread(String? sessionId) =>
        workspace.threads.firstWhere((t) => t.id == sessionId);
    final rootAgain = thread(_Catalog.kept.id);
    final midAgain = thread(id);
    final deepAgain = thread(deepId);
    expect(workspace.parentOf(midAgain), same(rootAgain));
    expect(workspace.parentOf(deepAgain), same(midAgain));
    expect(workspace.asidesAt(rootAgain).keys, [at]);

    // Folding an intermediate aside hides its children unless currently shown.
    workspace.toggleAsidesFolded(midAgain);
    await tester.pump();
    expect(_inSidebar(find.text('Deep aside')), findsNothing);
    workspace.select(deepAgain);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(_inSidebar(find.text('Deep aside')), findsOneWidget);

    // Deleting the intermediate aside cascades to its descendants and returns
    // view to the surviving ancestor.
    workspace.delete(midAgain);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(workspace.current, same(rootAgain));
    expect(workspace.threads, isNot(contains(midAgain)));
    expect(workspace.threads, isNot(contains(deepAgain)));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    expect(_Catalog.deleted, containsAll([id, deepId]));
    expect(_Catalog.deleted, isNot(contains(rootAgain.id)));
    await _stopAll(tester, workspace);
  });

  // /fork, as the sidebar's Fork, from the input.
  testWidgets('/fork opens a copy of the conversation, what follows sent '
      'there; never the agent\'s', (tester) async {
    final workspace = await _pumpLoaded(tester);
    final kept = await _showKept(tester, workspace);
    final copied = kept.session.itemCount;
    final sentBefore = _sent.length;

    final editor = tester.widget<MarkdownEditor>(
      find.byType(MarkdownEditor).last,
    );
    final controller = editor.controller as ComposerController;
    const text = '/fork Try it another way';
    controller.replace(
      0,
      controller.length,
      text,
      selection: const TextSelection.collapsed(offset: text.length),
    );
    editor.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    for (var i = 0; i < 20 && _Catalog.forks.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }

    final forked = workspace.threads.firstWhere(
      (thread) => thread.id == _Catalog.forks.single.id,
    );
    expect(workspace.current, same(forked));
    expect(workspace.threads, contains(same(kept)));
    expect(forked.title, '${kept.localizedTitle(englishLocalizations)} (fork)');
    expect(workspace.parentOf(forked), isNull);
    // Not sent where it was typed.
    expect(kept.session.itemCount, copied);
    expect(controller.text, isEmpty);

    // Sent in the copy, after what it copied.
    for (var i = 0; i < 20 && forked.session.itemCount <= copied; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    final asked = [
      for (var i = 0; i < forked.session.itemCount; i++)
        if (forked.session.itemAt(i) case UserMessageItem(:final text)) text,
    ];
    expect(asked.length, greaterThan(1));
    expect(asked.last, 'Try it another way');
    for (var i = 0; i < 20 && _sent.length <= sentBefore; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }
    final user = _sent.last.lastWhere((message) => message['type'] == 'user');
    expect(jsonEncode(user), contains('Try it another way'));
    expect(jsonEncode(_sent), isNot(contains('/fork')));
    await _stopAll(tester, workspace);
  });

  testWidgets('a finished turn\'s footer forks from there: up to the next '
      'message, or all of it after the last turn; the copy opened', (
    tester,
  ) async {
    final workspace = await _pumpLoaded(tester);
    final kept = await _showKept(tester, workspace);
    kept.session.send(
      const ComposerMessage(text: 'And once more, in Ask mode'),
    );
    for (var i = 0; i < 500 && kept.session.isStreaming; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(kept.session.isStreaming, isFalse);
    final asked = [
      for (var i = 0; i < kept.session.itemCount; i++)
        if (kept.session.itemAt(i) is UserMessageItem) i,
    ];
    expect(asked, hasLength(2));
    final second = kept.session.itemIdAt(asked.last);
    expect(second, isNotNull);

    final forks = find.byWidgetPredicate(
      (widget) =>
          widget is IdeHover && widget.message == englishLocalizations.turnFork,
    );
    expect(forks, findsNWidgets(2));

    Future<AgentThread> forkFrom(int which) async {
      final count = _Catalog.forks.length;
      await tester.tap(forks.at(which));
      for (var i = 0; i < 20 && _Catalog.forks.length == count; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
      await tester.pump();
      return workspace.threads.firstWhere(
        (thread) => thread.id == _Catalog.forks.last.id,
      );
    }

    final first = await forkFrom(0);
    expect(_Catalog.cuts, [second]);
    expect(workspace.current, same(first));
    expect(first.title, '${kept.localizedTitle(englishLocalizations)} (fork)');

    workspace.select(kept);
    await tester.pump();
    final last = await forkFrom(1);
    expect(_Catalog.cuts, [second, null]);
    expect(workspace.current, same(last));
    // Nothing sent in either.
    expect(jsonEncode(_sent), isNot(contains('(fork)')));
    await _stopAll(tester, workspace);
  });

  testWidgets('/fork where there is nothing to copy says so, sends nothing', (
    tester,
  ) async {
    final workspace = await _pumpLoaded(tester);
    final fresh = workspace.create();
    await tester.pump();
    final count = workspace.threads.length;

    final editor = tester.widget<MarkdownEditor>(
      find.byType(MarkdownEditor).last,
    );
    final controller = editor.controller as ComposerController;
    controller.replace(
      0,
      controller.length,
      '/fork',
      selection: const TextSelection.collapsed(offset: 5),
    );
    editor.focusNode!.requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // Offered among the commands; Enter takes it, the next sends it.
    expect(find.text(englishLocalizations.forkCommandDetail), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(find.text(englishLocalizations.forkUnavailable), findsOneWidget);
    expect(controller.text, isEmpty);
    expect(workspace.threads.length, count);
    expect(workspace.current, same(fresh));
    expect(fresh.session.itemCount, 0);
    expect(_Catalog.forks, isEmpty);
    await _stopAll(tester, workspace);
  });

  testWidgets('attached child (including cross-project) nests under parent, '
      'shows its project name, and can split beside its parent', (
    tester,
  ) async {
    final workspace = await _pumpLoaded(tester);
    final kept = await _showKept(tester, workspace);
    final other = workspace.projectAt('/tmp/mobile');

    final child1 = workspace.startAgent(other);
    workspace.rename(child1, 'Mobile worker');
    workspace.attachChild(child1, kept);
    child1.session.send(const ComposerMessage(text: 'check mobile'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();

    expect(workspace.parentOf(child1), same(kept));
    expect(workspace.asidesOf(kept), [same(child1)]);

    // Indented under the parent, with its own project name displayed.
    final parentRow = tester.getTopLeft(
      _inSidebar(find.text(kept.localizedTitle(englishLocalizations))),
    );
    final childFinder = _inSidebar(find.textContaining('Mobile worker'));
    expect(childFinder, findsOneWidget);
    final childRow = tester.getTopLeft(childFinder);
    expect(childRow.dy, greaterThan(parentRow.dy));
    expect(childRow.dx, greaterThan(parentRow.dx));
    expect(_inSidebar(find.textContaining('mobile')), findsAtLeastNWidgets(1));

    // Child row is draggable (can be dragged out onto chat panes to split).
    final dragSource = tester.widget<ChatDragSource>(
      find.ancestor(of: childFinder, matching: find.byType(ChatDragSource)),
    );
    expect(dragSource.drag, isNotNull);

    // Splitting beside its parent keeps both panes visible.
    workspace.openBeside(child1, kept, PaneSide.right);
    await tester.pump();
    expect(workspace.grid.contains(kept), isTrue);
    expect(workspace.grid.contains(child1), isTrue);

    // Selecting a second sibling replaces the sibling pane, keeping parent open.
    final child2 = workspace.startAgent(kept.project);
    workspace.rename(child2, 'Second worker');
    workspace.attachChild(child2, kept);
    child2.session.send(const ComposerMessage(text: 'check docs'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    workspace.select(child2);
    await tester.pump();
    expect(workspace.grid.contains(kept), isTrue);
    expect(workspace.grid.contains(child2), isTrue);
    expect(workspace.grid.contains(child1), isFalse);

    // Selecting a grandchild when [kept, child2] are split replaces child2
    // (the nearest ancestor) rather than kept; and with an earlier sibling
    // pane [kept, child1, grandChild], stepping back to child2 replaces
    // grandChild rather than child1.
    final grandChild = workspace.startAgent(kept.project, reuseEmpty: false);
    workspace.rename(grandChild, 'Grand worker');
    workspace.attachChild(grandChild, child2);
    grandChild.session.send(const ComposerMessage(text: 'check sub-docs'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    workspace.select(grandChild);
    await tester.pump();
    expect(workspace.grid.panes, [kept, grandChild]);

    workspace.openBeside(child1, grandChild, PaneSide.top);
    await tester.pump();
    expect(workspace.grid.panes, [kept, child1, grandChild]);
    workspace.select(grandChild);
    await tester.pump();
    workspace.select(child2);
    await tester.pump();
    expect(workspace.grid.panes, [kept, child1, child2]);

    await _stopAll(tester, workspace);
  });

  testWidgets('stepping back from 3+ levels keeps intermediate aside visible '
      'after Workspace rebuilds, and deep narrow sidebars show L-depth pills', (
    tester,
  ) async {
    final workspace = await _pumpLoaded(tester);
    final kept = await _showKept(tester, workspace);
    final first = await _askBeside(tester, workspace, kept, 'First aside');
    await tester.tap(find.widgetWithText(AgentStep, 'First aside'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    for (var i = 0; i < 20 && first.session.forkEndsAt == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    final second = await _askBeside(tester, workspace, first, 'Second aside');
    await tester.tap(find.widgetWithText(AgentStep, 'Second aside'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(workspace.current, same(second));

    // Step back from depth 3 (second) to depth 2 (first): mid-animation
    // Workspace notifications must keep `first`'s ChatScreen state in place
    // and let `second` finish sliding out instead of cutting it off.
    await tester.tap(find.text('First aside').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(workspace.current, same(first));
    State<StatefulWidget> firstState() => tester.state(
      find.byWidgetPredicate(
        (w) => w is ChatScreen && identical(w.session, first.session),
        skipOffstage: false,
      ),
    );
    final midAnimState = firstState();
    expect(
      find.byWidgetPredicate(
        (w) => w is ChatScreen && identical(w.session, second.session),
        skipOffstage: false,
      ),
      findsOneWidget,
    );

    // Notify mid-animation: `second` is still sliding out and `first`'s State
    // is never reparented or rebuilt.
    workspace.rename(kept, 'Root Chat Updated');
    await tester.pump(const Duration(milliseconds: 20));
    expect(firstState(), same(midAnimState));
    expect(
      find.byWidgetPredicate(
        (w) => w is ChatScreen && identical(w.session, second.session),
        skipOffstage: false,
      ),
      findsOneWidget,
    );

    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(workspace.current, same(first));
    expect(firstState(), same(midAnimState));

    final layers = find.byType(AsideLayers);
    expect(layers, findsOneWidget);
    final convLayers = find.descendant(
      of: layers,
      matching: find.byType(ConversationLayer),
    );
    expect(convLayers, findsNWidgets(4));
    final overLayer = convLayers.at(2);
    final overOpacities = tester
        .widgetList<Opacity>(
          find.descendant(of: overLayer, matching: find.byType(Opacity)),
        )
        .map((w) => w.opacity)
        .toList();
    final overTickers = tester
        .widgetList<TickerMode>(
          find.descendant(of: overLayer, matching: find.byType(TickerMode)),
        )
        .map((w) => w.enabled)
        .toList();
    expect(overOpacities, everyElement(1.0));
    expect(overTickers, everyElement(isTrue));
    // Over layer remains interactive: tapping its back button returns to root,
    // and re-selecting `first` works smoothly.
    await tester.tap(find.text('Root Chat Updated').last);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(workspace.current, same(kept));
    workspace.select(first);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(workspace.current, same(first));

    // Build a 10-level chain and verify depth pills appear once horizontal
    // indent clamps.
    var parent = second;
    for (var level = 3; level <= 10; level++) {
      final child = workspace.startAgent(kept.project, reuseEmpty: false);
      workspace.rename(child, 'Level $level');
      workspace.attachChild(child, parent);
      child.session.send(ComposerMessage(text: 'work $level'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      parent = child;
    }
    await tester.pump();
    expect(_inSidebar(find.text('Level 10')), findsOneWidget);
    expect(_inSidebar(find.text('L10')), findsOneWidget);

    await _stopAll(tester, workspace);
  });

  testWidgets('deleteArchived spares unarchived/cross-project descendants; '
      'local delete spares offline SSH asides; malformed/cyclic prefs heal; '
      'IDE tabs fall back to surviving ancestor', (tester) async {
    final store = MemoryPreferenceStore();
    await store.write({
      'sidebar': {
        'sshHosts': ['devbox'],
        'folders': ['ssh://devbox/srv/api'],
        'asides': {
          'remote-child': {
            'parent': 'remote-root',
            'from': 'remote-root',
            'at': 'msg-9',
          },
          'bad-at': {
            'parent': _Catalog.kept.id,
            'from': _Catalog.kept.id,
            'at': 123,
          },
          'cyc-a': {'parent': 'cyc-b', 'from': 'cyc-b'},
          'cyc-b': {'parent': 'cyc-a', 'from': 'cyc-a'},
          'cyc-mid': {'parent': 'cyc-a', 'from': 'cyc-a'},
          'cyc-leaf': {'parent': 'cyc-mid', 'from': 'cyc-mid'},
        },
        'foldedAsides': ['remote-root'],
      },
    });

    final workspace = await _pumpLoaded(tester, preferences: store);
    expect(workspace.loading, isFalse);
    final kept = await _showKept(tester, workspace);
    final localTemp = await _askBeside(tester, workspace, kept, 'Temp local');

    // Deleting a local conversation must NOT wipe unloaded remote SSH asides
    // or preserve only flattened fragments of a cycle's innocent subtree.
    workspace.delete(localTemp);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    final savedAfterLocalDelete = await store.read();
    final savedSidebar = savedAfterLocalDelete['sidebar']! as Map;
    final savedAsides = savedSidebar['asides']! as Map;
    final savedFolded = savedSidebar['foldedAsides']! as List;
    expect(savedAsides['remote-child'], isNotNull);
    expect(savedFolded, contains('remote-root'));
    expect((savedAsides['cyc-leaf']! as Map)['parent'], 'cyc-mid');

    // IDE chat tab falls back to surviving ancestor on deleteLater, rolls back
    // on undo without wiping tabs changed during the undo window, and marks an
    // unread surviving ancestor seen when falling back to it in the main grid.
    final child = await _askBeside(tester, workspace, kept, 'Active child');
    workspace.select(child);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    final prevSeq = kept.session.lastTurnEndSeq;
    kept.session.send(
      const ComposerMessage(text: 'And once more, in Ask mode'),
    );
    for (
      var i = 0;
      i < 500 &&
          (kept.session.lastTurnEndSeq == prevSeq || kept.session.isStreaming);
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(kept.unread, isTrue);

    final folder = kept.project.path;
    final closedDuringUndo = workspace.startAgent(
      kept.project,
      reuseEmpty: false,
    )..session.send(const ComposerMessage(text: 'tab to close'));
    final openedDuringUndo = workspace.startAgent(
      kept.project,
      reuseEmpty: false,
    )..session.send(const ComposerMessage(text: 'tab to keep'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    workspace.openIdeChat(folder, closedDuringUndo);
    workspace.openIdeChat(folder, child);
    expect(workspace.ideChats(folder), [closedDuringUndo, child]);
    expect(workspace.ideChat(folder), same(child));

    final undo = workspace.deleteLater([child]);
    expect(workspace.current, same(kept));
    expect(kept.unread, isFalse);
    expect(workspace.ideChats(folder), [closedDuringUndo, kept]);
    expect(workspace.ideChat(folder), same(kept));
    expect(workspace.asidesOf(kept), isNot(contains(child)));

    // User closes one tab and opens a new tab during the 5-second undo window.
    workspace.closeIdeChat(folder, closedDuringUndo);
    workspace.openIdeChat(folder, openedDuringUndo);
    expect(workspace.ideChats(folder), [kept, openedDuringUndo]);
    expect(workspace.ideChat(folder), same(openedDuringUndo));

    undo();
    expect(workspace.ideChats(folder), [child, openedDuringUndo]);
    expect(workspace.ideChat(folder), same(openedDuringUndo));
    expect(workspace.asidesOf(kept), contains(same(child)));

    // Archive root -> cascades to child & cross-project grandchild; then
    // unarchive child -> deleteArchived on root's project spares child and
    // crossGrand, and child hides back button to archived parent.
    final otherProject = workspace.projectAt('/tmp/other-proj');
    final crossGrand = workspace.startAgent(otherProject, reuseEmpty: false);
    workspace.rename(crossGrand, 'Cross grand');
    workspace.attachChild(crossGrand, child);
    crossGrand.session.send(const ComposerMessage(text: 'cross work'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));

    workspace.setArchived(kept, true);
    expect(kept.archived, isTrue);
    expect(child.archived, isTrue);
    expect(crossGrand.archived, isTrue);

    workspace.setArchivedAll([child], false);
    expect(kept.archived, isTrue);
    expect(child.archived, isFalse);
    expect(crossGrand.archived, isFalse);

    workspace.select(child);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    // Back button to archived root must not appear in active view.
    expect(
      tester
          .widgetList<ChatScreen>(find.byType(ChatScreen))
          .every((screen) => screen.back == null),
      isTrue,
    );

    workspace.deleteArchived(where: (t) => t.project == kept.project);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    expect(workspace.threads, isNot(contains(kept)));
    expect(workspace.threads, containsAll([child, crossGrand]));
    expect(workspace.parentOf(child), isNull);
    expect(workspace.parentOf(crossGrand), same(child));
    expect(_Catalog.deleted, contains(kept.id));
    expect(_Catalog.deleted, isNot(contains(child.id)));

    await _stopAll(tester, workspace);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 250));
  });

  testWidgets('pending fold persists once session id arrives; askBeside races '
      'with parent delete and child deleteLater undo cleanly; late sessionId '
      'on delete is purged from catalog', (tester) async {
    Completer<void>? pauseFork;
    Completer<void>? pauseHistory;
    Completer<void>? pauseStop;
    String? lateStopSessionId;

    late final KernelDescriptor raceClaude;
    raceClaude = KernelDescriptor(
      id: 'claude-code',
      label: 'Claude Code',
      icon: Icons.auto_awesome_rounded,
      description: '',
      catalog: _Catalog(),
      create: (context) {
        if (lateStopSessionId case final lateId? when context.resume == null) {
          lateStopSessionId = null;
          return _LateIdKernel(raceClaude, lateId, pauseStop!);
        }
        return ClaudeCodeKernel(
          raceClaude,
          context,
          start: (launch) async => _Recording(
            await MockClaudeCodeTransport.start(launch),
            launch.resume,
          ),
          readHistory: (session) async {
            if (pauseHistory case final gate?) await gate.future;
            return [
              for (final line in File(session.path!).readAsLinesSync())
                if (line.isNotEmpty)
                  (jsonDecode(line) as Map).cast<String, Object?>(),
            ];
          },
          forkSession: (cwd, id, into, {before, title}) async {
            if (pauseFork case final gate?) await gate.future;
            _Catalog.cuts.add(before);
            _Catalog.forks.add(
              SessionRecord(
                id: into,
                title: title ?? '',
                updatedAt: DateTime(2026, 9, 28),
                cwd: cwd,
                path: _history,
              ),
            );
            return _history;
          },
        );
      },
    );

    final store = MemoryPreferenceStore();
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final workspace = Workspace(kernels: [raceClaude], preferences: store);
    await tester.pumpWidget(BaoCodeApp(workspace: workspace));
    await tester.runAsync(workspace.load);
    await tester.pump();

    // 1. Folding before a parent has a session id persists once its id arrives.
    final pendingParent = workspace.startAgent(
      workspace.projectAt('/tmp/project'),
      reuseEmpty: false,
    );
    final pendingChild = workspace.startAgent(
      workspace.projectAt('/tmp/project'),
      reuseEmpty: false,
    );
    workspace.attachChild(pendingChild, pendingParent);
    expect(pendingParent.id, isNull);
    workspace.toggleAsidesFolded(pendingParent);
    expect(workspace.asidesFolded(pendingParent), isTrue);

    pendingParent.session.send(const ComposerMessage(text: 'get an id'));
    for (var i = 0; i < 30 && pendingParent.id == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    expect(pendingParent.id, isNotNull);
    expect(workspace.asidesFolded(pendingParent), isTrue);
    final savedFolded =
        ((await store.read())['sidebar']! as Map)['foldedAsides']! as List;
    expect(savedFolded, contains(pendingParent.id));

    // 2a. askBeside racing with parent deletion mid-fork leaves no orphan.
    final kept = await _showKept(tester, workspace);
    final victim = await _askBeside(tester, workspace, kept, 'Victim parent');
    for (var i = 0; i < 20 && victim.session.forkEndsAt == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    pauseFork = Completer<void>();
    final orphanFuture = workspace.askBeside(
      victim,
      const ComposerMessage(text: 'Orphan aside'),
    );
    workspace.delete(victim);
    final forksBefore = _Catalog.forks.length;
    pauseFork.complete();
    pauseFork = null;
    final orphanResult = await tester.runAsync(() => orphanFuture);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(orphanResult, isNull);
    final forkId = _Catalog.forks[forksBefore].id;
    expect(workspace.threads.any((t) => t.id == forkId), isFalse);
    expect(_Catalog.deleted, contains(forkId));

    // 2b. deleteLater([aside]) while history is still loading keeps its Undo.
    pauseHistory = Completer<void>();
    final undoAsideFuture = workspace.askBeside(
      kept,
      const ComposerMessage(text: 'Undoable aside'),
    );
    AgentThread? bornAside;
    for (var i = 0; i < 30 && bornAside == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      bornAside = workspace
          .asidesOf(kept)
          .where((t) => t.title == 'Undoable aside')
          .firstOrNull;
    }
    expect(bornAside, isNotNull);
    final undoAside = workspace.deleteLater([bornAside!]);
    pauseHistory.complete();
    pauseHistory = null;
    final abortedResult = await tester.runAsync(() => undoAsideFuture);
    expect(abortedResult, isNull);
    expect(_Catalog.deleted, isNot(contains(bornAside.id)));
    undoAside();
    expect(workspace.threads, contains(same(bornAside)));
    expect(workspace.parentOf(bornAside), same(kept));

    // 3. Deleting an agent with id == null whose sessionId arrives late before
    // `stopped` completes still deletes that late id from the catalog.
    pauseStop = Completer<void>();
    lateStopSessionId = 'late-session-99';
    final lateThread = workspace.startAgent(kept.project, reuseEmpty: false)
      ..session.send(const ComposerMessage(text: 'start slow'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(lateThread.id, isNull);
    workspace.delete(lateThread);
    pauseStop.complete();
    for (
      var i = 0;
      i < 30 && !_Catalog.deleted.contains('late-session-99');
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    expect(_Catalog.deleted, contains('late-session-99'));

    await _stopAll(tester, workspace);
  });
}

class _LateIdKernel implements AgentKernel {
  _LateIdKernel(this.descriptor, this._lateId, this._gate);

  @override
  final KernelDescriptor descriptor;
  final String _lateId;
  final Completer<void> _gate;
  final _events = StreamController<KernelEvent>.broadcast();
  final _stopped = Completer<void>();
  String? _id;

  @override
  Stream<KernelEvent> get events => _events.stream;

  @override
  KernelHealth get health => const KernelHealth(KernelHealthStatus.ready);

  @override
  String? get sessionId => _id;

  @override
  void send(KernelTurn turn) {}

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
    _gate.future.then((_) {
      _id = _lateId;
      _events.close();
      if (!_stopped.isCompleted) _stopped.complete();
    });
  }

  @override
  Future<void> get stopped => _stopped.future;
}
