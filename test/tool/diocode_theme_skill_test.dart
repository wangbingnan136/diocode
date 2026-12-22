// The diocode-theme skill's generator: what it packs installs as DioCode's
// own, its tint keeps text legible over the image, and illegible colors fail.

import 'dart:io';

import 'package:baocode/extensions/gallery/open_vsx_client.dart';
import 'package:baocode/extensions/theme_extensions.dart';
import 'package:baocode/extensions/window/json_state_store.dart';
import 'package:baocode/theme/theme_background.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../extensions/gallery/fixture_http.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('diocode-theme'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// Runs the generator into a folder of its own ([out]).
  Future<({int exitCode, String output, String vsix})> make(
    String out,
    List<String> args,
  ) async {
    final folder = p.join(dir.path, out);
    final result = await Process.run('dart', [
      p.join('.claude', 'skills', 'diocode-theme', 'make_theme.dart'),
      ...args,
      '--out',
      folder,
    ], runInShell: Platform.isWindows);
    final made = Directory(folder).existsSync()
        ? Directory(folder).listSync().single.path
        : '';
    return (
      exitCode: result.exitCode,
      output: '${result.stdout}${result.stderr}',
      vsix: made,
    );
  }

  /// A dark image; [brightEdge], with a white strip down its left edge.
  String image(String name, {bool brightEdge = false}) {
    final picture = img.Image(width: 160, height: 90);
    img.fill(picture, color: img.ColorRgb8(20, 24, 40));
    if (brightEdge) {
      img.fillRect(
        picture,
        x1: 0,
        y1: 0,
        x2: 7,
        y2: 89,
        color: img.ColorRgb8(255, 255, 255),
      );
    }
    final path = p.join(dir.path, name);
    File(path).writeAsBytesSync(img.encodePng(picture));
    return path;
  }

  test(
    'invalid input and low contrast never change the active install',
    () async {
      final data = p.join(dir.path, 'data');
      final args = [
        '--name',
        'Forest',
        '--accent',
        '#3FA66B',
        '--install',
        data,
      ];
      final first = await make('first', args);
      expect(first.exitCode, 0, reason: first.output);
      final index = File(p.join(data, 'extensions', 'extensions.json'));
      final before = index.readAsStringSync();
      final low = await make('low', [
        ...args,
        '--set',
        'editor.background=#777777',
      ]);
      expect(low.exitCode, 2, reason: low.output);
      expect(low.vsix, isNotEmpty);
      expect(index.readAsStringSync(), before);
      final invalid = await make('invalid', [
        ...args,
        '--set',
        'foreground=#FF00FFzz',
      ]);
      expect(invalid.exitCode, 64, reason: invalid.output);
      expect(index.readAsStringSync(), before);
    },
  );

  test('makes themes DioCode installs, their text legible', () async {
    final [calm, bright, colors, low, other, bare] = await Future.wait([
      make('calm', [image('calm.png'), '--name', '夜 2', '--mode', 'dark']),
      make('bright', [
        image('bright.png', brightEdge: true), '--name', '夜 2', //
        '--mode', 'both',
      ]),
      make('colors', ['--name', 'Forest', '--accent', '#3FA66B']),
      make('low', [
        '--name', 'Low', '--accent', '#3FA66B', //
        '--set', 'editor.background=#777777',
      ]),
      make('other', ['--name', '血 2', '--accent', '#B3262E']),
      make('bare', ['--name', 'No accent']),
    ]);
    for (final made in [calm, bright, colors, other]) {
      expect(made.exitCode, 0, reason: made.output);
    }
    expect(low.exitCode, 2, reason: low.output);
    expect(low.output, contains('LOW'));
    expect(bare.exitCode, 64, reason: bare.output);

    final extensions = ThemeExtensions(
      directory: p.join(dir.path, 'extensions'),
      gallery: OpenVsxClient(http: FixtureHttp(recorded: false)),
      enablement: JsonStateStore(
        p.join(dir.path, 'enablement.json'),
        writeDelay: Duration.zero,
      ),
    );
    addTearDown(extensions.dispose);
    for (final made in [calm, bright, colors, other]) {
      await extensions.install(made.vsix);
    }
    final themes = {
      for (final extension in await extensions.getInstalled())
        for (final theme
            in (extension.manifest.manifest['contributes']! as Map)['themes']
                as List)
          (theme as Map)['label']: ThemeBackground.read(
            p.normalize(p.join(extension.location, theme['path'] as String)),
          ),
    };
    // None took another's place: not the pair the single one's of its name,
    // nor a Chinese name another's with the same digit.
    expect(themes.keys, {'夜 2', '夜 2 Dark', '夜 2 Light', 'Forest', '血 2'});
    expect(themes['Forest'], isNull);
    expect(themes['夜 2']!.tint, 0.35);
    // The white edge is 5% of the image, but a fifth of the side bar.
    expect(themes['夜 2 Dark']!.tint, greaterThan(0.6));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
