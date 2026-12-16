import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:baocode/ide/ide_list.dart';
import 'package:baocode/sidebar/sidebar.dart';
import 'package:baocode/sidebar/sidebar_attention.dart'
    show sidebarAttentionButtonKey;
import 'package:baocode/workspace/preference_store.dart';

import 'sidebar_test.dart'
    show KeptCatalog, inSidebar, kept, keptThread, pumpApp, pumpKept;

/// The groups the user makes (By group), and the bell's inbox.
void main() {
  Finder chat(String id) =>
      inSidebar(find.textContaining(RegExp('^Chat $id\\b')));
  double top(WidgetTester tester, Finder finder) =>
      tester.getTopLeft(finder.first).dy;

  testWidgets('groups follow a new chat before its first message', (
    tester,
  ) async {
    final workspace = await pumpApp(tester);
    await tester.tap(inSidebar(find.text('New Chat')));
    await tester.pump();
    final thread = workspace.selected;
    expect(thread.id, isNull);
    workspace.setAgentGroup([thread], 'One');
    expect(workspace.agentGroupOf(thread), 'One');
    workspace.renameAgentGroup('One', 'Two');
    expect(workspace.agentGroupOf(thread), 'Two');
    workspace.removeAgentGroup('Two');
    expect(workspace.agentGroupOf(thread), isNull);
  });

  testWidgets('by group: agents listed under the groups they are put in, '
      'the others under Ungrouped; kept between runs', (tester) async {
    final store = MemoryPreferenceStore();
    KeptCatalog catalog() => KeptCatalog([
      kept('a', '/tmp/a', 1),
      kept('b', '/tmp/a', 2),
      kept('c', '/tmp/b', 3),
    ]);
    var workspace = await pumpKept(tester, catalog(), preferences: store);
    workspace
      ..sidebarGrouping = SidebarGrouping.custom.name
      ..setAgentGroup([
        keptThread(workspace, 'a'),
        keptThread(workspace, 'c'),
      ], 'Work');
    await tester.pump();

    expect(workspace.agentGroups, ['Work']);
    final work = inSidebar(find.text('Work'));
    final ungrouped = inSidebar(find.text('Ungrouped'));
    expect(top(tester, work), lessThan(top(tester, chat('a'))));
    expect(top(tester, chat('c')), lessThan(top(tester, ungrouped)));
    expect(top(tester, ungrouped), lessThan(top(tester, chat('b'))));

    // A group made with nothing in it yet still shows, to drop agents on.
    workspace.setAgentGroup(const [], 'Later');
    await tester.pump();
    expect(inSidebar(find.text('Later')), findsOneWidget);

    // The next run.
    await tester.pumpWidget(const SizedBox());
    workspace = await pumpKept(tester, catalog(), preferences: store);
    expect(workspace.agentGroups, ['Work', 'Later']);
    expect(workspace.agentGroupOf(keptThread(workspace, 'a')), 'Work');
    expect(workspace.agentGroupOf(keptThread(workspace, 'b')), isNull);

    // Renamed onto another, they are one; removed, its agents are in none.
    workspace.renameAgentGroup('Later', 'Work');
    expect(workspace.agentGroups, ['Work']);
    workspace.removeAgentGroup('Work');
    expect(workspace.agentGroups, isEmpty);
    expect(workspace.agentGroupOf(keptThread(workspace, 'a')), isNull);
  });

  testWidgets(
    'a pinned child appears once in Priority even when its parent is idle',
    (tester) async {
      final ws = await pumpKept(
        tester,
        KeptCatalog([kept('a', '/tmp/a', 1), kept('b', '/tmp/a', 2)]),
      );
      final child = keptThread(ws, 'b');
      ws.attachChild(child, keptThread(ws, 'a'));
      ws.setPinned(child, true);
      ws.sidebarInbox = true;
      await tester.pump();
      expect(inSidebar(find.text('Priority')), findsOneWidget);
      expect(chat('b'), findsOneWidget);
      expect(top(tester, chat('b')), lessThan(top(tester, chat('a'))));
      ws.sidebarInbox = false;
      await tester.pump();
      expect(ws.parentOf(child), keptThread(ws, 'a'));
    },
  );

  testWidgets('the bell shows the inbox: the pinned and what needs the user '
      'first, the others by day, each with its project at the end; the '
      'heading and folding as before; again, the list as it was', (
    tester,
  ) async {
    final workspace = await pumpKept(
      tester,
      KeptCatalog([
        kept('a', '/tmp/a', 1),
        kept('b', '/tmp/a', 2),
        kept('c', '/tmp/b', 60 * 24 * 3),
      ]),
    );
    workspace.setPinned(keptThread(workspace, 'a'), true);
    await tester.pump();
    expect(inSidebar(find.text('Pinned')), findsOneWidget);

    await tester.tap(find.byKey(sidebarAttentionButtonKey));
    await tester.pump();
    expect(workspace.sidebarInbox, isTrue);
    // The heading as it was.
    expect(inSidebar(find.text('By project')), findsOneWidget);
    expect(inSidebar(find.text('Pinned')), findsNothing);
    // The day headings as the inbox names them, from how long ago.
    String dayOf(int minutesAgo) {
      final now = DateTime.now();
      final at = now.subtract(Duration(minutes: minutesAgo));
      final days = DateTime(
        now.year,
        now.month,
        now.day,
      ).difference(DateTime(at.year, at.month, at.day)).inDays;
      return switch (days) {
        0 => 'Today',
        1 => 'Yesterday',
        < 7 => DateFormat.EEEE('en').format(at),
        _ => 'Older',
      };
    }

    final priority = inSidebar(find.text('Priority'));
    final today = inSidebar(find.text(dayOf(2)));
    expect(top(tester, priority), lessThan(top(tester, chat('a'))));
    expect(top(tester, chat('a')), lessThan(top(tester, today)));
    expect(top(tester, today), lessThan(top(tester, chat('b'))));
    expect(
      top(tester, inSidebar(find.text(dayOf(60 * 24 * 3)))),
      lessThan(top(tester, chat('c'))),
    );
    Finder projectOf(String id, String project) => find.descendant(
      of: find.ancestor(of: chat(id), matching: find.byType(IdeListRow)),
      matching: find.text(project),
    );
    expect(projectOf('a', 'a'), findsOneWidget);
    expect(projectOf('b', 'a'), findsOneWidget);
    expect(projectOf('c', 'b'), findsOneWidget);

    // A day folds as a group does.
    await tester.tap(today);
    await tester.pump();
    expect(chat('b'), findsNothing);

    await tester.tap(find.byKey(sidebarAttentionButtonKey));
    await tester.pump();
    expect(workspace.sidebarInbox, isFalse);
    expect(inSidebar(find.text('Priority')), findsNothing);
    expect(inSidebar(find.text('Pinned')), findsOneWidget);
  });
}
