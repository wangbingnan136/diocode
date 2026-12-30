import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baocode/chat/panels/goal_panel.dart';
import 'package:baocode/kernel/kernel_types.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    KernelGoal goal, {
    GoalActivity activity = GoalActivity.working,
    ValueChanged<String>? onSet,
    VoidCallback? onClear,
    VoidCallback? onPause,
    VoidCallback? onResume,
    VoidCallback? onDismiss,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            width: 600,
            child: GoalPanel(
              goal: goal,
              activity: activity,
              onSet: onSet,
              onClear: onClear,
              onPause: onPause,
              onResume: onResume,
              onDismiss: onDismiss ?? () {},
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('shows the goal and whether it is worked on', (tester) async {
    await pump(tester, const KernelGoal('all tests pass'));
    expect(find.text('Goal'), findsOneWidget);
    expect(find.text('all tests pass'), findsOneWidget);
    expect(find.text('In progress'), findsOneWidget);

    await pump(
      tester,
      const KernelGoal('all tests pass'),
      activity: GoalActivity.waiting,
    );
    expect(find.text('Waiting'), findsOneWidget);
  });

  testWidgets('counts the time it has been worked toward', (tester) async {
    await pump(
      tester,
      KernelGoal(
        'all tests pass',
        setAt: DateTime.now().subtract(const Duration(seconds: 27)),
      ),
    );
    expect(find.text(' · 27s'), findsOneWidget);
    // Its ticking stops with it.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('its time holds while nothing works on it', (tester) async {
    final goal = KernelGoal(
      'all tests pass',
      setAt: DateTime.now().subtract(const Duration(seconds: 27)),
    );
    // Not seen stopping: how long it went is not known.
    await pump(tester, goal, activity: GoalActivity.waiting);
    expect(find.textContaining(' · '), findsNothing);

    await pump(tester, goal);
    expect(find.text(' · 27s'), findsOneWidget);
    await pump(tester, goal, activity: GoalActivity.waiting);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text(' · 27s'), findsOneWidget);
    // Nothing ticks: a timer left pending would fail the test.
  });

  testWidgets('opened, it shows why it is not met yet and edits it', (
    tester,
  ) async {
    final set = <String>[];
    await pump(
      tester,
      const KernelGoal('all tests pass', checks: 2, lastReason: '1 fails'),
      onSet: set.add,
      onClear: () {},
    );
    await tester.tap(find.text('Goal'));
    await tester.pump();
    expect(find.text('Last check  1 fails', findRichText: true), findsOne);
    expect(find.text('checked 2 times'), findsOneWidget);

    await tester.tap(find.text('Edit goal'));
    await tester.pump();
    await tester.pump();
    // The agent works: the new one stops it, to be taken up at once.
    expect(find.text('Stops this turn to take effect now'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'all tests pass, twice');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(set, ['all tests pass, twice']);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('clearing asks first', (tester) async {
    var cleared = 0;
    await pump(
      tester,
      const KernelGoal('all tests pass'),
      onSet: (_) {},
      onClear: () => cleared++,
    );
    await tester.tap(find.text('Goal'));
    await tester.pump();
    await tester.tap(find.text('Clear goal'));
    await tester.pump();
    expect(cleared, 0);
    expect(find.text('Clear this goal?'), findsOneWidget);
    await tester.tap(find.text('Clear goal'));
    await tester.pump();
    expect(cleared, 1);
  });

  testWidgets('met, it says so and goes once seen a while', (tester) async {
    var dismissed = 0;
    await pump(
      tester,
      const KernelGoal('all tests pass'),
      onDismiss: () => dismissed++,
    );
    await pump(
      tester,
      const KernelGoal(
        'all tests pass',
        state: GoalState.met,
        duration: Duration(seconds: 27),
      ),
      onDismiss: () => dismissed++,
    );
    expect(find.textContaining('Met'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(dismissed, 0);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(dismissed, 1);
  });

  testWidgets('it is left for now and gone on with, where the agent can', (
    tester,
  ) async {
    final done = <String>[];
    Future<void> show(KernelGoal goal, GoalActivity activity) => pump(
      tester,
      goal,
      activity: activity,
      onPause: () => done.add('pause'),
      onResume: () => done.add('resume'),
    );
    final setAt = DateTime.now().subtract(const Duration(seconds: 27));
    await show(KernelGoal('tests pass', setAt: setAt), GoalActivity.working);
    await tester.tap(find.byIcon(Icons.pause_rounded));

    final paused = KernelGoal('tests pass', setAt: setAt, paused: true);
    await show(paused, GoalActivity.waiting);
    expect(find.text('Paused'), findsOneWidget);
    expect(find.text(' · 27s'), findsOneWidget);
    // At work on something else: its own time does not go on.
    await show(paused, GoalActivity.working);
    expect(find.text('Paused'), findsOneWidget);
    expect(find.textContaining(' · '), findsNothing);
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));

    // One it gave up on can be taken up again too; one met cannot.
    const failed = KernelGoal('tests pass', state: GoalState.failed);
    await show(failed, GoalActivity.waiting);
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    expect(done, ['pause', 'resume', 'resume']);
    await show(
      const KernelGoal('tests pass', state: GoalState.met),
      GoalActivity.waiting,
    );
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    await tester.pumpWidget(const SizedBox());

    // Claude Code has no such commands.
    for (final goal in [paused, failed, const KernelGoal('tests pass')]) {
      await pump(tester, goal);
      expect(find.byIcon(Icons.pause_rounded), findsNothing);
      expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one that cannot be met stays until dismissed', (tester) async {
    var dismissed = 0;
    await pump(
      tester,
      const KernelGoal('all tests pass', state: GoalState.failed),
      onDismiss: () => dismissed++,
    );
    await tester.pump(const Duration(seconds: 30));
    expect(find.text("Can't be met"), findsOneWidget);
    expect(dismissed, 0);
    await tester.tap(find.byIcon(Icons.close_rounded));
    expect(dismissed, 1);
  });
}
