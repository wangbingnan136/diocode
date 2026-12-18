import 'package:baocode/kernel/claude_code/claude_code_transport.dart';
import 'package:baocode/kernel/claude_code/claude_launch_additions.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _matcher(String command) => {
  'matcher': 'Bash',
  'hooks': [
    {'type': 'command', 'command': command},
  ],
};

void main() {
  tearDown(() {
    ClaudeLaunchAdditions.unregister('a');
    ClaudeLaunchAdditions.unregister('b');
  });

  test('nothing registered, or nothing to add just then: nothing added', () {
    expect(
      ClaudeLaunchAdditions.snapshot().settings(const {'env': {}}),
      isNull,
    );
    expect(
      ClaudeLaunchAdditions.snapshot().environment(const {
        'PATH': '/bin',
      }, windows: false),
      isEmpty,
    );

    ClaudeLaunchAdditions.register('a', () => null);
    expect(ClaudeLaunchAdditions.snapshot().settings(const {}), isNull);
    expect(
      ClaudeLaunchAdditions.snapshot().environment(const {
        'PATH': '/bin',
      }, windows: false),
      isEmpty,
    );
  });

  test('one launch reads a tool once, even if it is disabled before spawn', () {
    var reads = 0;
    ClaudeLaunchAdditions.register('a', () {
      reads++;
      return ClaudeLaunchAddition(
        path: '/kept/a',
        instructions: 'Use A.',
        hooks: {
          'PreToolUse': [_matcher('a')],
        },
      );
    });
    final current = ClaudeLaunchAdditions.snapshot();
    expect(current.settings(const {}), isNotNull);
    ClaudeLaunchAdditions.unregister('a');
    expect(current.told(const ClaudeLaunch(cwd: '/w')).instructions, 'Use A.');
    expect(current.environment(const {'PATH': '/bin'}, windows: false), {
      'PATH': '/kept/a:/bin',
    });
    expect(reads, 1);
    expect(ClaudeLaunchAdditions.snapshot().settings(const {}), isNull);
  });

  test('hooks go beside the launch\'s own, its other settings kept', () {
    ClaudeLaunchAdditions.register(
      'a',
      () => ClaudeLaunchAddition(
        hooks: {
          'PreToolUse': [_matcher('a')],
        },
      ),
    );
    ClaudeLaunchAdditions.register(
      'b',
      () => ClaudeLaunchAddition(
        hooks: {
          'PreToolUse': [_matcher('b')],
          'Stop': [_matcher('b-stop')],
        },
      ),
    );

    final settings = ClaudeLaunchAdditions.snapshot().settings({
      'env': {'X': '1'},
      'hooks': {
        'PreToolUse': [_matcher('own')],
      },
    })!;

    expect(settings['env'], {'X': '1'});
    expect(settings['hooks'], {
      'PreToolUse': [_matcher('own'), _matcher('a'), _matcher('b')],
      'Stop': [_matcher('b-stop')],
    });

    ClaudeLaunchAdditions.unregister('a');
    ClaudeLaunchAdditions.unregister('b');
    expect(ClaudeLaunchAdditions.snapshot().settings(const {}), isNull);
  });

  test('folders go first on the PATH, as the system writes it', () {
    ClaudeLaunchAdditions.register(
      'a',
      () => const ClaudeLaunchAddition(path: '/kept/a'),
    );
    ClaudeLaunchAdditions.register(
      'b',
      () => const ClaudeLaunchAddition(path: '/kept/b'),
    );

    expect(
      ClaudeLaunchAdditions.snapshot().environment(const {
        'PATH': '/usr/bin:/bin',
      }, windows: false),
      {'PATH': '/kept/a:/kept/b:/usr/bin:/bin'},
    );
    expect(
      ClaudeLaunchAdditions.snapshot().environment(const {
        'Path': r'C:\Windows',
      }, windows: true),
      {'Path': r'/kept/a;/kept/b;C:\Windows'},
    );
    expect(
      ClaudeLaunchAdditions.snapshot().environment(const {}, windows: false),
      {'PATH': '/kept/a:/kept/b'},
    );
    // No hooks: the settings are left as they are.
    expect(ClaudeLaunchAdditions.snapshot().settings(const {}), isNull);
  });

  test('what features tell the agent comes after the launch\'s own '
      'instructions, and not in a prompt that is all its own', () {
    const launch = ClaudeLaunch(cwd: '/w', instructions: 'Be brief.');
    const bare = ClaudeLaunch(cwd: '/w');
    expect(ClaudeLaunchAdditions.snapshot().told(launch), same(launch));

    // A folder alone tells nothing.
    ClaudeLaunchAdditions.register(
      'a',
      () => const ClaudeLaunchAddition(path: '/kept/a'),
    );
    expect(ClaudeLaunchAdditions.snapshot().told(launch), same(launch));

    ClaudeLaunchAdditions.register(
      'a',
      () => const ClaudeLaunchAddition(instructions: 'Output is short.'),
    );
    ClaudeLaunchAdditions.register(
      'b',
      () => const ClaudeLaunchAddition(instructions: 'B is here.'),
    );
    expect(
      ClaudeLaunchAdditions.snapshot().told(launch).instructions,
      'Be brief.\n\nOutput is short.\n\nB is here.',
    );
    expect(
      ClaudeLaunchAdditions.snapshot().told(bare).instructions,
      'Output is short.\n\nB is here.',
    );
    // It reaches the CLI as the rest of what it is told does.
    final arguments = ClaudeLaunchAdditions.snapshot().told(launch).arguments;
    expect(
      arguments[arguments.indexOf('--append-system-prompt') + 1],
      endsWith('Be brief.\n\nOutput is short.\n\nB is here.'),
    );

    const own = ClaudeLaunch(
      cwd: '/w',
      instructions: 'Title it.',
      ownPrompt: true,
    );
    expect(ClaudeLaunchAdditions.snapshot().told(own), same(own));
  });
}
