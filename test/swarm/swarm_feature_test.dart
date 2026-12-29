import 'dart:io';

import 'package:baocode/chat/chat_session.dart';
import 'package:baocode/chat/panels/chat_dock_panels.dart';
import 'package:baocode/chat/side_panel/side_panel_pages.dart';
import 'package:baocode/feature_plugins.dart';
import 'package:baocode/kernel/agent_kernel.dart';
import 'package:baocode/kernel/claude_code/claude_launch_additions.dart';
import 'package:baocode/kernel/claude_code/claude_code_transport.dart';
import 'package:baocode/kernel/claude_code/claude_sdk_tools.dart';
import 'package:baocode/kernel/kernel_types.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/swarm/swarm_board.dart';
import 'package:baocode/swarm/swarm_feature.dart';
import 'package:baocode/swarm/swarm_files.dart';
import 'package:baocode/swarm/swarm_graph.dart';
import 'package:baocode/swarm/swarm_panel.dart';
import 'package:baocode/swarm/swarm_runtime.dart';
import 'package:baocode/swarm/swarm_tools.dart';
import 'package:baocode/theme/codicons.dart';
import 'package:baocode/workspace/workspace.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('swarm-feature'));
  tearDown(() => folder.deleteSync(recursive: true));

  test(
    'the first post survives a shutdown before the first members snapshot',
    () async {
      final files = SwarmFiles(folder.path);
      final board = SwarmBoard();
      board.members['coordinator'] = SwarmBoardMember('coordinator');
      files.append('lead', board.post('coordinator', 'hello').post);
      await files.written;
      final restored = (await files.load())['lead']!;
      expect(restored.posts.single.text, 'hello');
      expect(restored.members['coordinator']!.conversation, 'lead');
      expect(restored.members['coordinator']!.asleep, isTrue);
    },
  );

  test('a truncated multilingual post does not hide the saved swarm', () async {
    final files = SwarmFiles(folder.path);
    final board = SwarmBoard(title: 'test');
    board.members['coordinator'] = SwarmBoardMember('coordinator');
    final entry = board.post('coordinator', '第一条').post;
    files
      ..append('lead', entry)
      ..keep('lead', board);
    await files.written;
    final log = File(p.join(folder.path, 'boards', 'lead', 'board.jsonl'));
    await log.writeAsBytes([123, 34, 0xe4, 0xb8], mode: FileMode.append);
    final restored = (await files.load())['lead']!;
    expect(restored.posts.single.text, '第一条');
    files.append('lead', restored.post('coordinator', '第二条').post);
    await files.written;
    expect((await files.load())['lead']!.posts.map((p) => p.text), [
      '第一条',
      '第二条',
    ]);
  });

  Future<List<String>> offered(String cwd) async {
    final answer = await ClaudeSdkTools.handle({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'tools/list',
    }, ClaudeSdkCall(cwd: cwd));
    return [
      for (final tool
          in ((answer['result'] as Map)['tools'] as List).cast<Map>())
        tool['name'] as String,
    ];
  }

  test(
    'off until the user turns it on; then its command, its tools and its '
    'page of each conversation\'s side panel; off again, none of them',
    () async {
      final workspace = Workspace.mock();
      addTearDown(workspace.dispose);
      final files = SwarmFiles(folder.path);
      final on = <List<String>>[];
      FeaturePlugins.restore(const [], (_) {}, keepOn: on.add);
      addTearDown(() => FeaturePlugins.unregister('swarm'));
      ClaudeLaunch launch() => ClaudeLaunchAdditions.snapshot().told(
        const ClaudeLaunch(cwd: '/app', instructions: 'Its own.'),
      );
      final chat = ChatSession(
        historyCount: 0,
        kernelContext: const KernelContext(cwd: '/app'),
      );
      addTearDown(chat.dispose);
      final remote = ChatSession(
        historyCount: 0,
        kernelContext: const KernelContext(cwd: 'ssh://box/app'),
      );
      addTearDown(remote.dispose);
      List<String> pages(ChatSession of) => [
        for (final page in SidePanelPages.of(of)) page.id,
      ];
      Future<void> written() async {
        for (var i = 0; i < 100 && launch().skillsDirectory == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }

      Future<void> expectNone() async {
        expect(pages(chat), isEmpty);
        expect(await offered('/app'), isNot(contains('swarm')));
        expect(launch().skillsDirectory, isNull);
        expect(workspace.conversationSetup, isNull);
      }

      FeaturePlugins.register(swarmFeature(workspace, files: files));
      expect(FeaturePlugins.isOn('swarm'), isFalse);
      await expectNone();

      FeaturePlugins.setOn('swarm', true);
      expect(on.last, ['swarm']);
      expect(pages(chat), ['swarm']);
      expect(await offered('/app'), containsAll(SwarmTools.names));
      // Not where there is no /swarm: on another machine.
      expect(pages(remote), isEmpty);
      expect(await offered('ssh://box/app'), isNot(contains('swarm')));
      await written();
      final skills = launch().skillsDirectory!;
      expect(launch().instructions, 'Its own.');
      expect(launch().arguments, containsAllInOrder(['--add-dir', skills]));
      // As any command of a project's, and none of the user's own touched.
      expect(p.isWithin(folder.path, skills), isTrue);
      expect(
        File(p.join(skills, '.claude', 'skills', 'swarm', 'SKILL.md'))
            .readAsStringSync(),
        contains('# You lead a swarm'),
      );

      FeaturePlugins.setOn('swarm', false);
      await expectNone();
      // And once more, as the first time.
      FeaturePlugins.setOn('swarm', true);
      expect(pages(chat), ['swarm']);
      await written();
      FeaturePlugins.setOn('swarm', false);
      await expectNone();
    },
  );

  group('the panel', () {
    late Workspace workspace;
    late SwarmRuntime runtime;
    setUp(() {
      workspace = Workspace.mock();
      runtime = SwarmRuntime(workspace);
    });
    tearDown(() {
      runtime.dispose();
      workspace.dispose();
    });

    /// Beside the conversation of [id].
    Future<void> show(
      WidgetTester tester,
      String id, {
      Size size = const Size(820, 700),
    }) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final session = _Named(id);
      addTearDown(session.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SwarmPanel(
              runtime: runtime,
              host: SidePanelPageHost(session: session, showBeside: (_) {}),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Future<void> open(WidgetTester tester, String tab) async {
      await tester.tap(find.byKey(ValueKey('swarm-tab-$tab')));
      await tester.pump();
    }

    /// One led by [id], whose conversations are gone.
    Swarm add(
      String id,
      String title, {
      List<String> workers = const [],
      String brief = 'your part',
    }) {
      final board = SwarmBoard(title: title);
      board.members[SwarmBoard.coordinator] = SwarmBoardMember(
        SwarmBoard.coordinator,
        conversation: id,
      );
      if (workers.isNotEmpty) {
        board.add(SwarmBoard.coordinator, [
          for (final name in workers)
            (
              member: SwarmBoardMember(
                name,
                conversation: '$id-$name',
                model: 'DeepSeek · routing group',
              ),
              brief: brief,
            ),
        ]);
      }
      return runtime.swarms[id] = Swarm(id, board);
    }

    testWidgets('seven workers fit a narrow board and a detached window', (
      tester,
    ) async {
      final swarm = add(
        'a',
        'Review the whole application',
        workers: [
          'architecture',
          'agent-core',
          'ide',
          'engineering',
          'security-remote',
          'monitor',
          'narrator',
        ],
      );
      swarm.board.post('security-remote', '@coordinator [done] reviewed');
      await show(tester, 'a-narrator', size: const Size(520, 760));
      for (final tab in ['overview', 'board', 'graph']) {
        await open(tester, tab);
        for (final width in [520.0, 360.0, 320.0, 314.2, 640.0]) {
          tester.view.physicalSize = Size(width, 760);
          await tester.pump();
        }
      }
    });

    test('the graph puts every card in its size, none over another', () {
      for (final workers in [0, 1, 4, 9, 40]) {
        for (final view in const [
          Size(640, 700),
          Size(1022, 200),
          Size(400, 700),
          Size(280, 700),
        ]) {
          final SwarmGraphLayout(:cards, :size, :scale) = SwarmGraphLayout(
            workers,
            view,
          );
          final reason = '$workers in $view';
          expect(cards, hasLength(workers + 1), reason: reason);
          expect(scale, inInclusiveRange(0.1, 1), reason: reason);
          for (final (i, card) in cards.indexed) {
            expect(
              card.expandToInclude(Offset.zero & size),
              Offset.zero & size,
              reason: reason,
            );
            expect(
              cards.skip(i + 1).any(card.overlaps),
              isFalse,
              reason: reason,
            );
          }
        }
      }
      // Beside the lead, in one column where there is the height for it…
      final beside = SwarmGraphLayout(4, const Size(640, 700));
      expect(beside.scale, 1);
      expect({
        for (final card in beside.cards.skip(1)) card.left,
      }, hasLength(1));
      expect(beside.cards[1].left, greaterThan(beside.cards[0].right));
      // …in more where there is not, and under it in a narrow panel.
      final low = SwarmGraphLayout(4, const Size(1022, 200));
      expect({for (final card in low.cards.skip(1)) card.left}, hasLength(2));
      final narrow = SwarmGraphLayout(4, const Size(280, 700));
      expect(narrow.scale, 1);
      expect(narrow.cards[1].top, greaterThan(narrow.cards[0].bottom));
    });

    testWidgets('the graph goes back through what was said, post by post or '
        'by itself, and back to now', (tester) async {
      final swarm = add('a', 'Audit', workers: ['bili', 'xhs']);
      swarm.board
        ..post('bili', '@xhs look at the cover')
        ..post('xhs', '@all [done] it is fine')
        ..kill('xhs');
      await show(tester, 'a');
      await open(tester, 'graph');
      expect(find.byType(Opacity), findsOneWidget);
      Future<void> press(String button) async {
        await tester.tap(find.byTooltip(button));
        await tester.pump();
      }

      expect(find.text('4/4'), findsOneWidget);
      expect(find.text('#4 xhs  → @all  [done] it is fine'), findsOneWidget);
      expect(find.text('1 post'), findsOneWidget);
      expect(find.text('@all 1'), findsOneWidget);

      await press('Previous post');
      expect(find.text('3/4'), findsOneWidget);
      expect(find.text('#3 bili  → @xhs  look at the cover'), findsOneWidget);
      // As it was then: xhs had not said anything, nor ended.
      expect(find.text('@all 1'), findsNothing);
      expect(find.byType(Opacity), findsNothing);
      expect(find.text('1 post'), findsOneWidget);
      expect(find.text('2 posts'), findsOneWidget);
      // One that comes meanwhile does not take it away from there.
      swarm.board.post('bili', '@coordinator more');
      await show(tester, 'a');
      expect(find.text('3/5'), findsOneWidget);

      await press('Back to the start');
      expect(find.text('0/5'), findsOneWidget);
      expect(find.text('The start: 5 posts from here'), findsOneWidget);
      expect(find.text('2 posts'), findsNothing);

      await press('Play');
      expect(find.text('1/5'), findsOneWidget);
      for (var at = 2; at <= 5; at++) {
        await tester.pump(const Duration(milliseconds: 900));
        expect(find.text('$at/5'), findsOneWidget);
      }
      // At the end it has stopped.
      expect(find.byTooltip('Play'), findsOneWidget);
      expect(find.text('#5 bili  → @Lead  more'), findsOneWidget);

      // To any of them, on the track; and by the keys from there.
      final track = find.byWidgetPredicate(
        (w) => w is Semantics && (w.properties.slider ?? false),
      );
      await tester.tapAt(tester.getRect(track).centerLeft + const Offset(5, 0));
      await tester.pump();
      expect(find.text('0/5'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.text('1/5'), findsOneWidget);
      await tester.tap(find.text('Live'));
      await tester.pump();
      expect(find.text('5/5'), findsOneWidget);
    });

    testWidgets('a card is dragged where one wants it, and is still there '
        'beside another conversation, until it is put back', (tester) async {
      add('a', 'Audit', workers: ['bili', 'xhs']);
      await show(tester, 'a');
      await open(tester, 'graph');
      final card = find.byKey(const ValueKey('swarm-card-bili'));
      final other = find.byKey(const ValueKey('swarm-card-xhs'));
      final (at, others) = (tester.getRect(card), tester.getRect(other));
      const by = Offset(-70, 90);
      for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
        final from = tester.getRect(card);
        await tester.drag(card, by, kind: kind);
        await tester.pump();
        expect(tester.getRect(card), rectMoreOrLessEquals(from.shift(by)));
      }
      expect(tester.getRect(other), others);

      await tester.pumpWidget(const SizedBox());
      await show(tester, 'a-xhs');
      expect(tester.getRect(card), rectMoreOrLessEquals(at.shift(by * 2)));
      // Never out of reach.
      final corner = tester.getTopLeft(find.byType(InteractiveViewer));
      for (final (by, to) in [
        (const Offset(-5000, -5000), corner),
        (const Offset(50, 50), corner + const Offset(50, 50)),
      ]) {
        await tester.drag(card, by);
        await tester.pump();
        expect(tester.getTopLeft(card), offsetMoreOrLessEquals(to));
      }
      await tester.tap(find.text('Reset'));
      await tester.pump();
      expect(tester.getRect(card), at);
      expect(find.text('Reset'), findsNothing);
      // A click is no drag.
      await tester.tap(card);
      await tester.pump();
      expect(find.text('Reset'), findsNothing);
    });

    testWidgets('the graph is zoomed, and put back', (tester) async {
      add('a', 'Audit', workers: ['bili', 'xhs']);
      await show(tester, 'a');
      await open(tester, 'graph');
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('Reset'), findsNothing);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(find.byType(SwarmGraph)),
          scrollDelta: const Offset(0, -100),
        ),
      );
      await tester.pump();
      expect(find.text('100%'), findsNothing);
      await tester.tap(find.text('Reset'));
      await tester.pump();
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('Reset'), findsNothing);
    });

    testWidgets('says how to start one where there is none', (tester) async {
      add('other', 'Not its own', workers: ['parser']);
      await show(tester, 'chat');
      expect(find.textContaining('Type /swarm'), findsOneWidget);
      expect(find.text('Not its own'), findsNothing);
      // One named but never manned is none.
      add('chat', 'Nothing');
      await show(tester, 'chat');
      expect(find.textContaining('Type /swarm'), findsOneWidget);
    });

    testWidgets('has the swarm the conversation is in, its lead\'s or a '
        'worker\'s, whose others may be gone', (tester) async {
      final swarm = add('a', 'The parser', workers: ['parser', 'old']);
      swarm.board
        ..post('parser', '@coordinator [done] it **works**')
        ..kill('old');
      add('b', 'Another', workers: ['docs']);
      for (final id in ['a', 'a-parser']) {
        await show(tester, id);
        expect(find.text('The parser'), findsOneWidget);
        expect(find.text('Another'), findsNothing);
        await open(tester, 'overview');
        expect(find.text('this conversation'), findsOneWidget);
        expect(find.text('Lead'), findsOneWidget);
        expect(find.text('Its conversation is gone'), findsOneWidget);
        expect(
          find.text('Its conversation is gone · DeepSeek'),
          findsOneWidget,
        );
        expect(find.text('Ended · DeepSeek'), findsOneWidget);
        await open(tester, 'board');
        expect(find.text('#3'), findsOneWidget);
        expect(find.text('@coordinator'), findsOneWidget);
        expect(find.text('Done'), findsOneWidget);
      }
    });

    testWidgets('collapses briefs by default and expands them on tap', (
      tester,
    ) async {
      add(
        'a',
        'Audit',
        workers: ['viewer'],
        brief: 'Check the cover.\n\nDetailed secret line at bottom.',
      );
      await show(tester, 'a');
      await open(tester, 'board');
      expect(find.text('Expand'), findsOneWidget);
      expect(find.text('Collapse'), findsNothing);

      await tester.tap(find.text('Expand'));
      await tester.pump();
      expect(find.text('Collapse'), findsOneWidget);
      expect(find.textContaining('Detailed secret line'), findsWidgets);

      await tester.tap(find.text('Collapse'));
      await tester.pump();
      expect(find.text('Expand'), findsOneWidget);
    });

    testWidgets('filters by type and member, and fits narrow side panels', (
      tester,
    ) async {
      final swarm = add('a', 'Audit', workers: ['bili', 'xhs']);
      swarm.board.post('bili', '@coordinator frame check ready');
      await show(tester, 'a');
      await open(tester, 'board');

      expect(find.text('All (3)'), findsOneWidget);
      expect(find.text('Updates (1)'), findsOneWidget);
      expect(find.text('Tasks (2)'), findsOneWidget);

      await tester.tap(find.text('Updates (1)'));
      await tester.pump();
      expect(find.text('Expand'), findsNothing);
      expect(find.text('#3'), findsOneWidget);

      await tester.tap(find.text('All (3)'));
      await tester.pump();
      expect(find.text('Expand'), findsNWidgets(2));

      // Filter by xhs: should show only xhs's brief (#2), hiding bili's #3.
      await tester.tap(find.text('xhs').first);
      await tester.pump();
      expect(find.text('@xhs'), findsWidgets);
      expect(find.text('#3'), findsNothing);

      await show(tester, 'a', size: const Size(480, 700));
      expect(find.text('All members'), findsOneWidget);
      expect(find.text('bili'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'the roster accepts every model in the picker individually and in bulk',
      (tester) async {
        runtime.dispose();
        runtime = _PickerRuntime(workspace);
        final swarm = add('review', 'Review');
        final draft = runtime.stageDraft(swarm, SwarmBoard.coordinator, [
          for (final name in ['reader', 'checker'])
            (
              name: name,
              role: '',
              brief: 'Review',
              model: _PickerRuntime.models.first,
              copies: false,
            ),
        ]);
        await show(tester, 'review');
        final worker = draft.workers.first;
        final picker = find.byKey(ValueKey('swarm-draft-model-${worker.id}'));
        for (final option in _PickerRuntime.models.reversed) {
          await tester.tap(picker);
          await tester.pumpAndSettle();
          final item = find.byWidgetPredicate(
            (w) => w is PopupMenuItem<KernelOption> && w.value == option,
          );
          expect(
            tester.widget<PopupMenuItem<KernelOption>>(item).enabled,
            isTrue,
          );
          await tester.tap(item);
          await tester.pumpAndSettle();
          expect(worker.modelId, option.id);
        }
        await tester.tap(find.text('Set all models…'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('GPT-6.3 Astra'));
        await tester.pumpAndSettle();
        expect(
          draft.workers.map((w) => w.modelId),
          everyElement('openai/gpt-6.3-astra'),
        );
      },
    );

    testWidgets(
      'support roles can be added on the card and overview stays off the board',
      (tester) async {
        runtime.dispose();
        runtime = _PickerRuntime(workspace);
        final it = add('r', 'Review');
        final draft = runtime.stageDraft(it, SwarmBoard.coordinator, [
          (
            name: 'reader',
            role: '',
            brief: 'check',
            model: _PickerRuntime.models.first,
            copies: false,
          ),
        ]);
        await show(tester, 'r', size: const Size(600, 850));
        await tester.tap(find.text('+ Monitor (stall checks)'));
        await tester.pump();
        await tester.tap(find.text('+ Narrator (overview)'));
        await tester.pump();
        expect(draft.activeWorkers.map((w) => w.name), [
          'reader',
          'monitor',
          'narrator',
        ]);
        expect(find.text('Confirm & launch (3)'), findsOneWidget);
        expect(find.text('swarm_monitor'), findsOneWidget);
        expect(find.text('swarm_narrator'), findsOneWidget);
        expect(it.board.liveWorkers, isEmpty);
        final running = add('s', 'Report', workers: ['reader', 'narrator']);
        running.board
          ..overview = 'Reviewing the changes'
          ..overviewSeq = 2;
        await show(tester, 's', size: const Size(490, 730));
        expect(find.textContaining('Reviewing the changes'), findsOneWidget);
        expect(running.board.head, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('shows launch confirmation card for staged drafts and supports '
        'editing, toggling worktree, adding workers, and sending back', (
      tester,
    ) async {
      final swarm = add('a', 'Three-platform audit');
      const model = KernelOption(
        'deepseek',
        'DeepSeek',
        Codicons.organization,
        '',
      );
      runtime.stageDraft(swarm, SwarmBoard.coordinator, [
        (
          name: 'bili',
          role: 'B站',
          brief: 'Audit Bilibili cut',
          model: model,
          copies: false,
        ),
        (
          name: 'xhs',
          role: '小红书',
          brief: 'Audit Xiaohongshu cover',
          model: model,
          copies: false,
        ),
      ]);
      await show(tester, 'a');

      expect(find.text('Confirm roster'), findsOneWidget);
      expect(find.text('Confirm & launch (2)'), findsOneWidget);
      expect(find.text('Shared dir'), findsNWidgets(2));

      // Toggle xhs off -> count updates to 1.
      final xhsId = swarm.draft!.workers[1].id;
      await tester.tap(find.byKey(ValueKey('swarm-draft-check-$xhsId')));
      await tester.pump();
      expect(find.text('Confirm & launch (1)'), findsOneWidget);

      // Toggle bili to own branch.
      final biliId = swarm.draft!.workers[0].id;
      await tester.tap(find.byKey(ValueKey('swarm-draft-ws-$biliId')));
      await tester.pump();
      expect(find.text('Own branch'), findsOneWidget);
      expect(swarm.draft!.workers[0].copies, isTrue);

      // Add a custom worker row.
      await tester.tap(find.text('Add worker'));
      await tester.pump();
      expect(swarm.draft!.workers.length, 3);
      expect(find.text('Confirm & launch (2)'), findsOneWidget);

      // Send back with feedback folds round 1 cleanly.
      await tester.tap(find.text('Send back'));
      await tester.pump();
      await tester.enterText(
        find.byType(TextField).last,
        'Merge into 1 worker',
      );
      await tester.tap(find.text('Send feedback'));
      await tester.pump();
      expect(
        find.textContaining(
          'Roster round 1 (2) · Sent back: Merge into 1 worker',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('supports boss direct board posting and single-worker kill', (
      tester,
    ) async {
      final swarm = add('a', 'Audit', workers: ['bili', 'xhs']);
      await show(tester, 'a');
      await open(tester, 'board');

      // A typo keeps the message editable and never posts to @all.
      final field = find.byKey(const ValueKey('swarm-boss-input'));
      final head = swarm.board.head;
      await tester.enterText(field, '@bilii check');
      await tester.tap(find.byKey(const ValueKey('swarm-boss-send')));
      await tester.pumpAndSettle();
      expect(swarm.board.head, head);
      expect(tester.widget<TextField>(field).controller!.text, '@bilii check');
      expect(find.textContaining('@bilii is no member'), findsOneWidget);

      // Post directly as the user from the board composer.
      await tester.enterText(
        find.byKey(const ValueKey('swarm-boss-input')),
        '@bili check first 15 seconds',
      );
      await tester.tap(find.byKey(const ValueKey('swarm-boss-send')));
      await tester.pump();
      expect(find.textContaining('@bilii is no member'), findsNothing);
      expect(find.text('You'), findsOneWidget);
      expect(swarm.board.posts.last.agent, SwarmBoard.user);
      expect(swarm.board.posts.last.text, '@bili check first 15 seconds');

      // Open xhs control drawer and end only xhs.
      await open(tester, 'overview');
      await tester.tap(find.byKey(const ValueKey('swarm-menu-xhs')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('swarm-kill-xhs')));
      await tester.pump();
      expect(swarm.board.members['xhs']!.killed, isTrue);
      expect(swarm.board.members['bili']!.killed, isFalse);
      expect(find.text('Ended (1)'), findsOneWidget);

      // A narrow panel has the same.
      await show(tester, 'a', size: const Size(320, 700));
      await tester.tap(find.byKey(const ValueKey('swarm-menu-bili')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('swarm-kill-bili')));
      await tester.pump();
      expect(swarm.board.members['bili']!.killed, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ChatDockPanels registers and clears feature dock cards', (
      tester,
    ) async {
      final session = _Named('dock-test');
      addTearDown(session.dispose);
      ChatDockPanels.register(
        ChatDockPanel(
          id: 'test-feature',
          build: (_, s) =>
              s.sessionId == 'dock-test' ? const Text('Docked card') : null,
        ),
      );
      addTearDown(() => ChatDockPanels.unregister('test-feature'));

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) =>
                Column(children: ChatDockPanels.buildAll(context, session)),
          ),
        ),
      );
      expect(find.text('Docked card'), findsOneWidget);

      ChatDockPanels.unregister('test-feature');
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) =>
                Column(children: ChatDockPanels.buildAll(context, session)),
          ),
        ),
      );
      expect(find.text('Docked card'), findsNothing);
    });
  });
}

class _Named extends ChatSession {
  _Named(this._id) : super(historyCount: 0);

  final String _id;

  @override
  String? get sessionId => _id;
}

class _PickerRuntime extends SwarmRuntime {
  _PickerRuntime(super.workspace);

  static const models = [
    KernelOption(
      'claudecode/claude-opus-5-6',
      'Claude Opus 5.6',
      Icons.abc,
      '',
    ),
    KernelOption('openai/gpt-6.3-astra', 'GPT-6.3 Astra', Icons.abc, ''),
    KernelOption('freecode/gemini-neon', 'Gemini Helium', Icons.abc, ''),
    KernelOption('group/fallback', 'Routing group', Icons.abc, ''),
    KernelOption('@plugin:gemini/default', 'Default', Icons.abc, ''),
  ];

  @override
  List<KernelOption> workerModelOptions(Swarm swarm) => models;
}
