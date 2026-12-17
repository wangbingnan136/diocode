import 'dart:io';

import 'package:bao_editor/monaco/vs/base/common/json.dart' as json;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'workbench_theme.dart';

/// A color theme's background image: `bao.background` in its file,
/// `{"image": "./background.jpg", "tint": 0.6}`, the image's path relative
/// to the theme file. The agents' window shows it under everything, the
/// side bar's and the conversations' colors over it ([tint], see
/// AppColors). Only an extension's theme has one: its file is on disk.
@immutable
class ThemeBackground {
  const ThemeBackground(this.image, this.tint);

  final File image;

  /// How much of the side bar's color covers the image: 0 none, 1 all.
  final double tint;

  static ThemeBackground? _current;
  static bool _valid = false, _hooked = false;

  /// The current theme's: its file read once for each theme applied.
  static ThemeBackground? get current {
    if (_valid) return _current;
    if (!_hooked) {
      _hooked = true;
      WorkbenchThemeService.registerActiveThemeHook(() => _valid = false);
    }
    _valid = true;
    return _current = read(WorkbenchThemeService.instance.colorTheme.location);
  }

  /// The background the theme file at [location] gives; null for none, or
  /// for a bundled theme (an asset, not a file).
  static ThemeBackground? read(String? location) {
    if (location == null || !p.isAbsolute(location)) return null;
    final Object? theme;
    try {
      theme = json.parse(File(location).readAsStringSync());
    } on FileSystemException {
      return null;
    }
    if (theme is! Map || theme['bao.background'] is! Map) return null;
    final background = theme['bao.background'] as Map;
    final image = background['image'];
    if (image is! String) return null;
    final file = File(p.normalize(p.join(p.dirname(location), image)));
    if (!file.existsSync()) return null;
    final tint = background['tint'];
    return ThemeBackground(
      file,
      tint is num ? tint.toDouble().clamp(0.0, 1.0) : 0.6,
    );
  }
}
