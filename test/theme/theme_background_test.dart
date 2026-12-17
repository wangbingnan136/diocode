// A color theme's background image (`bao.background`): read from an
// extension theme's file, and the window's surfaces see-through over it.

import 'dart:io';

import 'package:baocode/theme/app_theme.dart';
import 'package:baocode/theme/theme_background.dart';
import 'package:baocode/theme/workbench_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory extension;
  late String themeFile;
  late File image;
  final previous = WorkbenchThemeService.instance;

  setUp(() {
    extension = Directory.systemTemp.createTempSync('theme-background');
    Directory(p.join(extension.path, 'themes')).createSync();
    image = File(p.join(extension.path, 'themes', 'background.jpg'))
      ..writeAsBytesSync([0]);
    themeFile = p.join(extension.path, 'themes', 'night.json');
    File(themeFile).writeAsStringSync('''
{
  // As the image theme skill writes it.
  "type": "dark",
  "colors": {"sideBar.background": "#202020", "editor.background": "#282828"},
  "bao.background": {"image": "./background.jpg", "tint": 0.5}
}''');
  });

  tearDown(() {
    WorkbenchThemeService.instance = previous;
    extension.deleteSync(recursive: true);
  });

  test('a theme with an image shows it under see-through surfaces', () async {
    final service = WorkbenchThemeService()..restore(setting: 'Bao Dark');
    WorkbenchThemeService.instance = service;
    await service.initialize();
    await service.setExtensionThemes([
      (
        extensionId: 'acme.night',
        location: extension.path,
        theme: {
          'label': 'Night',
          'uiTheme': 'vs-dark',
          'path': './themes/night.json',
        },
      ),
    ]);
    expect(ThemeBackground.current, isNull);
    expect(AppColors.windowCanvas, AppColors.background);

    await service.setColorTheme('Night');
    final background = ThemeBackground.current!;
    expect(background.image.path, image.path);
    expect(background.tint, 0.5);
    expect(AppColors.windowCanvas.a, 0);
    expect(AppColors.sidebarSurface.a, closeTo(0.5, 0.01));
    expect(AppColors.conversationSurface.a, closeTo(0.75, 0.01));

    await service.setColorTheme('Bao Dark');
    expect(ThemeBackground.current, isNull);
    expect(AppColors.sidebarSurface.a, 1);
  });

  test('none for a bundled theme, nor without its key or its image', () {
    expect(ThemeBackground.read(themeFile)?.tint, 0.5);
    expect(ThemeBackground.read('themes/theme-bao/bao-dark.json'), isNull);
    image.deleteSync();
    expect(ThemeBackground.read(themeFile), isNull);
    File(themeFile).writeAsStringSync('{"colors": {}}');
    expect(ThemeBackground.read(themeFile), isNull);
  });
}
