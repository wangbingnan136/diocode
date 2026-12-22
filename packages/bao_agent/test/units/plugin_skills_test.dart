import 'dart:io';

import 'package:bao_agent/src/config/extensions.dart';
import 'package:bao_agent/src/config/paths.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('plugin skill paths may name a single skill or a collection', () {
    final root = Directory.systemTemp.createTempSync('plugin-skills-');
    addTearDown(() => root.deleteSync(recursive: true));
    void skill(String folder, String body) {
      File(p.join(root.path, folder, 'SKILL.md'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(body);
    }

    skill(
      'single',
      '---\nname: build\ndisable-model-invocation: true\n---\nRun',
    );
    skill('single/references', 'Not another skill');
    skill('collection/test', 'Run tests');
    skill('extra', 'Read me');
    skill('extra/examples', 'Not another skill');
    final commands = loadPromptCommands(
      paths: AgentPaths(
        home: root.path,
        configDir: p.join(root.path, 'config'),
      ),
      cwd: root.path,
      plugins: [
        Plugin(
          id: 'demo@local',
          name: 'demo',
          root: root.path,
          manifest: const {
            'skills': ['./single', './collection'],
          },
        ),
      ],
      extraSkillDirs: [p.join(root.path, 'extra'), p.join(root.path, 'single')],
    );
    expect(commands.map((c) => c.name), ['demo:build', 'demo:test', 'extra']);
    expect(commands.first.modelInvocable, isFalse);
    expect(commands.first.userInvocable, isTrue);
  });
}
