import 'dart:io';

import 'package:baocode/feature_plugins.dart';
import 'package:baocode/kernel/claude_code/claude_code_transport.dart';
import 'package:baocode/kernel/claude_code/claude_launch_additions.dart';
import 'package:baocode/rtk/rtk_feature.dart';
import 'package:baocode/rtk/rtk_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

class _Rtk extends RtkRuntime {
  @override
  String? folder;

  @override
  String? version;

  @override
  bool downloading = false;

  @override
  String? error;

  int follows = 0;

  @override
  Future<void> follow() async => follows++;
}

void main() {
  const launch = ClaudeLaunch(cwd: '/w', instructions: 'Be brief.');

  setUp(() => FeaturePlugins.restore(const [], (_) {}));
  tearDown(() => FeaturePlugins.unregister(rtkFeatureId));

  test('on: local sessions get the hook, the RTK kept first on their PATH, '
      'and its note for the agent; off: none of them', () {
    final rtk = _Rtk()..folder = '/kept/bin';
    FeaturePlugins.register(rtkFeature(rtk));

    expect(rtk.follows, 1);
    expect(ClaudeLaunchAdditions.settings(const {})!['hooks'], {
      'PreToolUse': [
        {
          'matcher': 'Bash',
          'hooks': [
            {'type': 'command', 'command': 'rtk hook claude'},
          ],
        },
      ],
    });
    expect(
      ClaudeLaunchAdditions.environment(const {
        'PATH': '/usr/bin',
      }, windows: false),
      {'PATH': '/kept/bin:/usr/bin'},
    );
    // And the agent is told its commands' output is condensed, and how to
    // have one as it is.
    final told = ClaudeLaunchAdditions.told(launch).instructions!;
    expect(told, startsWith('Be brief.\n\n# Command output\n'));
    expect(told, contains('condensed'));
    expect(told, contains('`rtk bypass <cmd>`'));

    FeaturePlugins.setOn(rtkFeatureId, false);

    expect(ClaudeLaunchAdditions.told(launch), same(launch));
    expect(ClaudeLaunchAdditions.settings(const {}), isNull);
    expect(
      ClaudeLaunchAdditions.environment(const {
        'PATH': '/usr/bin',
      }, windows: false),
      isEmpty,
    );
  });

  test('none kept yet: no hook, which would fail every command', () {
    final rtk = _Rtk();
    FeaturePlugins.register(rtkFeature(rtk));

    // Nor a word of output being condensed, which it is not.
    expect(ClaudeLaunchAdditions.told(launch), same(launch));
    expect(ClaudeLaunchAdditions.settings(const {}), isNull);
    expect(
      ClaudeLaunchAdditions.environment(const {
        'PATH': '/usr/bin',
      }, windows: false),
      isEmpty,
    );

    // Downloaded since: the next session has it.
    rtk.folder = '/kept/bin';
    expect(ClaudeLaunchAdditions.settings(const {}), isNotNull);
  });

  test('what starts sessions and lists features does not name it', () {
    for (final path in const [
      'lib/kernel/claude_code/process_transport_io.dart',
      'lib/kernel/claude_code/claude_launch_additions.dart',
      'lib/feature_plugins.dart',
      'lib/customize/feature_plugin_row.dart',
      'lib/customize/agent_plugins_pane.dart',
    ]) {
      expect(
        File(path).readAsStringSync(),
        // Not `startKernel`: the name on its own, however it is cased.
        isNot(contains(RegExp(r'\brtk|Rtk|RTK'))),
        reason: path,
      );
    }
  });
}
