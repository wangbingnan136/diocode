import 'package:baocode/chat/chat_screen.dart';
import 'package:baocode/customize/feature_plugin_row.dart';
import 'package:baocode/feature_plugins.dart';
import 'package:baocode/ide/ide_switch.dart';
import 'package:baocode/keybindings/keybinding_service.dart';
import 'package:baocode/main.dart';
import 'package:baocode/sidebar/sidebar.dart';
import 'package:baocode/theme/codicons.dart';
import 'package:baocode/workbench_pages.dart';
import 'package:baocode/workspace/workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A feature with a page of its own, counting how it was turned on and off.
class _Feature {
  int starts = 0;
  int stops = 0;

  late final plugin = FeaturePlugin(
    id: 'test',
    icon: Codicons.note,
    label: (_) => 'Test feature',
    description: (_) => 'What it does',
    start: () {
      starts++;
      WorkbenchPages.register(
        WorkbenchPage(
          id: 'test',
          icon: Codicons.note,
          label: (_) => 'Test feature',
          build: (_, _) => const Text('Test feature page'),
        ),
      );
      return () {
        stops++;
        WorkbenchPages.unregister('test');
      };
    },
  );
}

void main() {
  late List<List<String>> kept;

  setUp(() {
    kept = [];
    FeaturePlugins.restore(const [], kept.add);
  });
  tearDown(() => FeaturePlugins.unregister('test'));

  test('on as it is registered; off and on as the user asks, which is kept; '
      'one the user had off stays off', () {
    final feature = _Feature();
    FeaturePlugins.register(feature.plugin);
    expect(FeaturePlugins.isOn('test'), isTrue);
    expect((feature.starts, feature.stops), (1, 0));

    FeaturePlugins.setOn('test', false);
    expect(FeaturePlugins.isOn('test'), isFalse);
    expect((feature.starts, feature.stops), (1, 1));
    expect(kept.last, ['test']);
    // Asked again for what it is: nothing.
    FeaturePlugins.setOn('test', false);
    expect((feature.starts, feature.stops), (1, 1));

    FeaturePlugins.setOn('test', true);
    expect((feature.starts, feature.stops), (2, 1));
    expect(kept.last, isEmpty);

    // The app starts again with it off.
    FeaturePlugins.unregister('test');
    FeaturePlugins.restore(const ['test'], kept.add);
    final again = _Feature();
    FeaturePlugins.register(again.plugin);
    expect(FeaturePlugins.isOn('test'), isFalse);
    expect(again.starts, 0);
    expect(FeaturePlugins.all.single.id, 'test');
  });

  test('one that is not a part of the app is off until the user turns it '
      'on, which is kept apart; registered again, it keeps its place', () {
    final keptOn = <List<String>>[];
    FeaturePlugins.restore(const [], kept.add, keepOn: keptOn.add);
    var starts = 0;
    FeaturePlugin tool(String described) => FeaturePlugin(
      id: 'tool',
      icon: Codicons.note,
      builtIn: false,
      label: (_) => 'A tool',
      description: (_) => described,
      start: () {
        starts++;
        return () {};
      },
    );
    addTearDown(() => FeaturePlugins.unregister('tool'));
    FeaturePlugins.register(tool('first'));
    FeaturePlugins.register(_Feature().plugin);
    expect(FeaturePlugins.isOn('tool'), isFalse);
    expect(starts, 0);

    FeaturePlugins.setOn('tool', true);
    expect(starts, 1);
    expect(keptOn.last, ['tool']);
    // Not among the ones off: those are the parts of the app.
    expect(kept, isEmpty);

    // As the catalog has it anew: in the same place, and on still.
    FeaturePlugins.register(tool('second'));
    expect(FeaturePlugins.all.map((plugin) => plugin.id), ['tool', 'test']);
    expect(starts, 2);

    FeaturePlugins.setOn('tool', false);
    expect(keptOn.last, isEmpty);

    // The app starts again with it on.
    FeaturePlugins.unregister('tool');
    FeaturePlugins.restore(const [], kept.add, on: const ['tool']);
    FeaturePlugins.register(tool('third'));
    expect(FeaturePlugins.isOn('tool'), isTrue);
  });

  testWidgets('its row: its name over what it does, and its switch', (
    tester,
  ) async {
    final feature = _Feature();
    FeaturePlugins.register(feature.plugin);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: FeaturePluginRow(plugin: feature.plugin)),
      ),
    );
    expect(find.text('Test feature'), findsOneWidget);
    expect(find.text('What it does'), findsOneWidget);
    expect(tester.widget<IdeSwitch>(find.byType(IdeSwitch)).value, isTrue);

    await tester.tap(find.byType(IdeSwitch));
    await tester.pump();
    expect(FeaturePlugins.isOn('test'), isFalse);
    expect(tester.widget<IdeSwitch>(find.byType(IdeSwitch)).value, isFalse);

    await tester.tap(find.byType(IdeSwitch));
    await tester.pump();
    expect(FeaturePlugins.isOn('test'), isTrue);
  });

  testWidgets('turned off while its page shows: the chat again, and its row '
      'gone; on again, its row back', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    KeybindingService.instance = KeybindingService();
    addTearDown(() => KeybindingService.instance = KeybindingService());
    FeaturePlugins.register(_Feature().plugin);
    await tester.pumpWidget(BaoCodeApp(workspace: Workspace.mock()));
    await tester.pumpAndSettle();
    final row = find.descendant(
      of: find.byType(Sidebar),
      matching: find.text('Test feature'),
    );

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('Test feature page'), findsOneWidget);

    FeaturePlugins.setOn('test', false);
    await tester.pumpAndSettle();
    expect(find.text('Test feature page'), findsNothing);
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(row, findsNothing);

    FeaturePlugins.setOn('test', true);
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    expect(find.byType(ChatScreen), findsOneWidget);
  });
}
