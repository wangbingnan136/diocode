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
    expect(ClaudeLaunchAdditions.settings(const {'env': {}}), isNull);
    expect(
      ClaudeLaunchAdditions.environment(const {'PATH': '/bin'}, windows: false),
      isEmpty,
    );

    ClaudeLaunchAdditions.register('a', () => null);
    expect(ClaudeLaunchAdditions.settings(const {}), isNull);
    expect(
      ClaudeLaunchAdditions.environment(const {'PATH': '/bin'}, windows: false),
      isEmpty,
    );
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

    final settings = ClaudeLaunchAdditions.settings({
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
    expect(ClaudeLaunchAdditions.settings(const {}), isNull);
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
      ClaudeLaunchAdditions.environment(const {
        'PATH': '/usr/bin:/bin',
      }, windows: false),
      {'PATH': '/kept/a:/kept/b:/usr/bin:/bin'},
    );
    expect(
      ClaudeLaunchAdditions.environment(const {
        'Path': r'C:\Windows',
      }, windows: true),
      {'Path': r'/kept/a;/kept/b;C:\Windows'},
    );
    expect(ClaudeLaunchAdditions.environment(const {}, windows: false), {
      'PATH': '/kept/a:/kept/b',
    });
    // No hooks: the settings are left as they are.
    expect(ClaudeLaunchAdditions.settings(const {}), isNull);
  });
}
