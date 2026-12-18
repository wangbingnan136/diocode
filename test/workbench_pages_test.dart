import 'dart:io';

import 'package:baocode/chat/chat_screen.dart';
import 'package:baocode/keybindings/keybinding_service.dart';
import 'package:baocode/main.dart';
import 'package:baocode/sidebar/sidebar.dart';
import 'package:baocode/theme/codicons.dart';
import 'package:baocode/workbench_pages.dart';
import 'package:baocode/workspace/workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

WorkbenchPage _page(String id) => WorkbenchPage(
  id: id,
  icon: Codicons.note,
  label: (_) => 'Page $id',
  build: (_, _) => Text('Body $id'),
);

Finder _row(String id) =>
    find.descendant(of: find.byType(Sidebar), matching: find.text('Page $id'));

Future<void> _pumpApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  KeybindingService.instance = KeybindingService();
  addTearDown(() => KeybindingService.instance = KeybindingService());
  await tester.pumpWidget(BaoCodeApp(workspace: Workspace.mock()));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('pages the window never saw: their rows, one in place of the '
      'chat, the other in its place, and the chat again', (tester) async {
    WorkbenchPages.register(_page('a'));
    WorkbenchPages.register(_page('b'));
    addTearDown(() {
      WorkbenchPages.unregister('a');
      WorkbenchPages.unregister('b');
    });
    await _pumpApp(tester);
    expect(find.byType(ChatScreen), findsOneWidget);

    await tester.tap(_row('a'));
    await tester.pumpAndSettle();
    expect(find.text('Body a'), findsOneWidget);
    expect(find.byType(ChatScreen), findsNothing);

    await tester.tap(_row('b'));
    await tester.pumpAndSettle();
    expect(find.text('Body a'), findsNothing);
    expect(find.text('Body b'), findsOneWidget);

    // The row of the one shown: the chat again.
    await tester.tap(_row('b'));
    await tester.pumpAndSettle();
    expect(find.text('Body b'), findsNothing);
    expect(find.byType(ChatScreen), findsOneWidget);
  });

  testWidgets('none registered: no row, and the app as it is', (tester) async {
    await _pumpApp(tester);
    expect(_row('a'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(Sidebar),
        matching: find.text('Scheduled tasks'),
      ),
      findsNothing,
    );
    expect(find.byType(ChatScreen), findsOneWidget);
  });

  test('the window and the sidebar name no page: the scheduled tasks are '
      'only registered (schedule_page.dart)', () {
    final names = RegExp(
      r'schedule/|Scheduled?Task|ScheduleTools|scheduleTitle|onSchedule'
      r'|\b_?scheduling\b',
    );
    for (final path in ['lib/workbench.dart', 'lib/sidebar/sidebar.dart']) {
      final found = names.allMatches(File(path).readAsStringSync());
      expect(found.map((match) => match.group(0)), isEmpty, reason: path);
    }
  });
}
