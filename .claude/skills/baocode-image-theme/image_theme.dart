// Makes a BaoCode theme from an image: the image as the window's background
// (`bao.background`, see lib/theme/theme_background.dart), and Bao Dark or
// Bao Light with its hues moved to the image's, packed as a .vsix to drop on
// BaoCode's window. Every color keeps its tone (lightness), so text contrast
// stays the base theme's; only hue and chroma change.
//
//   dart run .claude/skills/baocode-image-theme/image_theme.dart <image>
//       [--name "Theme Name"] [--mode auto|dark|light] [--accent '#RRGGBB']
//       [--tint 0..1] [--out DIR] [--install DATA_DIR]
//
// --tint: how much the side bar's color covers the image (default 0.6);
// the conversations cover half of what it leaves.
// --install: also put it in that BaoCode data folder's extensions/, as its
// Install from VSIX does; BaoCode lists it after its next start.
//
// shortcut: archive and material_color_utilities come in transitively (via
// image and flutter); declare them in pubspec.yaml if this moves into lib/.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:bao_editor/monaco/vs/base/common/json.dart' as jsonc;
import 'package:image/image.dart' as img;
import 'package:material_color_utilities/material_color_utilities.dart';
import 'package:path/path.dart' as p;

const _usage =
    'Usage: dart run .claude/skills/baocode-image-theme/image_theme.dart '
    "<image> [--name NAME] [--mode auto|dark|light] [--accent '#RRGGBB'] "
    '[--tint 0..1] [--out DIR] [--install DATA_DIR]';

/// The repository: three folders up from this script.
final _root = p.normalize(
  p.join(p.dirname(Platform.script.toFilePath()), '..', '..', '..'),
);

/// Colors whose hue means something (errors red, additions green, the
/// terminal's ANSI colors): never swapped for the accent, only harmonized.
final _semantic = RegExp(
  'ansi|error|warning|info|git|diff|merge|conflict|charts|bracket|symbolIcon|'
  'debug|testing|added|modified|deleted|removed|inserted|invalid',
  caseSensitive: false,
);

Future<void> main(List<String> args) async {
  String? image;
  final opts = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    if (args[i].startsWith('--') && i + 1 < args.length) {
      opts[args[i].substring(2)] = args[++i];
    } else {
      image ??= args[i];
    }
  }
  if (image == null) _fail(_usage);
  final mode = opts['mode'] ?? 'auto';
  if (!const {'auto', 'dark', 'light'}.contains(mode)) _fail(_usage);
  final tint = double.tryParse(opts['tint'] ?? '0.6');
  if (tint == null || tint < 0 || tint > 1) _fail(_usage);

  // The image's pixels, small: what the colors are picked from.
  final decoded = img.decodeImage(await File(image).readAsBytes());
  if (decoded == null) _fail('Not an image this can read: $image');
  // The background: upright (a phone photo's EXIF), at most 2560 pixels a
  // side, as a JPEG.
  final upright = img.bakeOrientation(decoded);
  final background = img.encodeJpg(
    math.max(upright.width, upright.height) > 2560
        ? img.copyResize(
            upright,
            width: upright.width >= upright.height ? 2560 : null,
            height: upright.width < upright.height ? 2560 : null,
          )
        : upright,
    quality: 90,
  );
  final rgba = decoded.convert(format: img.Format.uint8, numChannels: 4);
  final small = rgba.width > 128 ? img.copyResize(rgba, width: 128) : rgba;
  final pixels = [
    for (final px in small)
      if (px.a > 127)
        0xFF000000 | px.r.toInt() << 16 | px.g.toInt() << 8 | px.b.toInt(),
  ];
  if (pixels.isEmpty) _fail('The image is fully transparent.');

  final counts = (await QuantizerCelebi().quantize(pixels, 128)).colorToCount;
  final seeds = Score.score(counts, desired: 4);
  final meanTone =
      pixels.map(ColorUtils.lstarFromArgb).reduce((a, b) => a + b) /
      pixels.length;
  final dark = mode == 'auto' ? meanTone <= 60 : mode == 'dark';

  // The greys lean to the image's main color; the accent is its first vivid
  // one (the main color is often a dull sky or wall).
  final mood = Hct.fromInt(seeds.first);
  final accentArgb = switch (opts['accent']) {
    null => seeds.firstWhere(
      (seed) => Hct.fromInt(seed).chroma >= 30,
      orElse: () => seeds.first,
    ),
    final hex => _parse(hex)?.rgb ?? _fail('Not a #RRGGBB color: $hex'),
  };
  final accent = Hct.fromInt(accentArgb);

  final base = _Theme.load(
    p.join(
      _root,
      'packages/bao_editor/assets/textmate/themes/theme-bao/themes',
      'bao-${dark ? 'dark' : 'light'}-color-theme.json',
    ),
  );
  final baseAccent = Hct.fromInt(
    _parse(base.colors['button.background']!)!.rgb,
  );
  // A hint of the main color in the greys; less for a muted image.
  final neutralChroma = math.min(6.0, mood.chroma / 4);
  // The accent as strong as Bao's, unless the image is more muted.
  final accentChromaCap = math.max(accent.chroma, 24.0);

  /// [value] moved to the image's hues; [key] a workbench color's id, empty
  /// for syntax colors (never swapped for the accent).
  String recolor(String value, [String key = '']) {
    final color = _parse(value);
    if (color == null) return value;
    final hct = Hct.fromInt(color.rgb);
    final int out;
    if (hct.chroma < 10) {
      out = Hct.from(mood.hue, neutralChroma, hct.tone).toInt();
    } else if (key.isNotEmpty &&
        !_semantic.hasMatch(key) &&
        _hueGap(hct.hue, baseAccent.hue) < 30) {
      final chroma = math.min(hct.chroma, accentChromaCap);
      out = Hct.from(accent.hue, chroma, hct.tone).toInt();
    } else {
      out = Blend.harmonize(color.rgb, accentArgb);
    }
    return _format(out, color.alpha);
  }

  final colors = {
    for (final MapEntry(:key, :value) in base.colors.entries)
      key: recolor(value, key),
  };
  final name = opts['name'] ?? p.basenameWithoutExtension(image);
  final theme = {
    r'$schema': 'vscode://schemas/color-theme',
    'name': name,
    'type': dark ? 'dark' : 'light',
    if (base.semanticHighlighting) 'semanticHighlighting': true,
    'colors': colors,
    'tokenColors': [
      for (final rule in base.tokens) _recolorRule(rule, recolor),
    ],
    'semanticTokenColors': {
      for (final MapEntry(:key, :value) in base.semantic.entries)
        key: value is String ? recolor(value) : _recolorRule(value, recolor),
    },
    'bao.background': {'image': './background.jpg', 'tint': tint},
  };

  // A new version each time: a folder BaoCode has not loaded, so a theme
  // made again under the same name shows its new colors.
  final slug = _slug(name);
  final manifest = {
    'name': slug,
    'displayName': name,
    'publisher': 'baocode-image',
    'version': '1.0.${DateTime.now().millisecondsSinceEpoch ~/ 1000}',
    'description':
        'Made from ${p.basename(image)}: Bao ${dark ? 'Dark' : 'Light'} '
        'with accent ${_format(accentArgb, '')}.',
    'engines': {'vscode': '^1.70.0'},
    'categories': ['Themes'],
    'contributes': {
      'themes': [
        {
          'label': name,
          'uiTheme': dark ? 'vs-dark' : 'vs',
          'path': './themes/color-theme.json',
        },
      ],
    },
  };
  const json = JsonEncoder.withIndent('\t');
  final files = {
    'package.json': utf8.encode(json.convert(manifest)),
    'themes/background.jpg': background,
    'themes/color-theme.json': utf8.encode(json.convert(theme)),
  };
  final archive = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    archive.addFile(ArchiveFile.bytes('extension/$key', value));
  }
  final outDir =
      opts['out'] ?? p.join(Directory.systemTemp.path, 'baocode-image-themes');
  final vsix = File(p.join(outDir, '$slug.vsix'));
  await vsix.parent.create(recursive: true);
  await vsix.writeAsBytes(ZipEncoder().encodeBytes(archive));
  final installed = switch (opts['install']) {
    null => null,
    final dataDir => await _install(
      manifest,
      files,
      p.join(dataDir, 'extensions'),
    ),
  };

  // The report: what was picked, and the text contrast against Bao's.
  final total = counts.values.fold(0, (a, b) => a + b);
  stdout
    ..writeln(
      'Image mean tone: ${meanTone.toStringAsFixed(1)} '
      '-> ${dark ? 'dark' : 'light'}${mode == 'auto' ? ' (auto)' : ''}',
    )
    ..writeln('Accent candidates (best first, share of the image):');
  for (final seed in seeds) {
    final share = 100 * (counts[seed] ?? 0) / total;
    final hct = Hct.fromInt(seed);
    stdout.writeln(
      '  ${_format(seed, '')}  hue ${hct.hue.round()}, '
      'chroma ${hct.chroma.round()}, ${share.toStringAsFixed(1)}%',
    );
  }
  stdout
    ..writeln('Background: the image, side bar tint $tint')
    ..writeln('Greys lean to: ${_format(seeds.first, '')}')
    ..writeln(
      'Accent used: ${_format(accentArgb, '')}'
      '${opts['accent'] != null ? ' (--accent)' : ''}',
    )
    ..writeln('Contrast (Bao -> new; text pairs should stay >= 4.5):');
  var weak = false;
  for (final (fg, bg) in const [
    ('foreground', 'editor.background'),
    ('foreground', 'sideBar.background'),
    ('descriptionForeground', 'sideBar.background'),
    ('editor.foreground', 'editor.background'),
    ('button.foreground', 'button.background'),
    ('textLink.foreground', 'editor.background'),
  ]) {
    final before = _contrast(base.colors[fg], base.colors[bg]);
    final after = _contrast(colors[fg], colors[bg]);
    if (before == null || after == null) continue;
    final drop = after < 4.5 && before >= 4.5;
    weak |= drop;
    stdout.writeln(
      '  $fg on $bg: ${before.toStringAsFixed(2)} -> '
      '${after.toStringAsFixed(2)}${drop ? '  LOW' : ''}',
    );
  }
  for (final id in const [
    'sideBar.background',
    'editor.background',
    'foreground',
    'button.background',
    'focusBorder',
  ]) {
    stdout.writeln('  $id: ${colors[id]}');
  }
  stdout.writeln('VSIX: ${vsix.path}');
  if (installed != null) {
    stdout.writeln(
      'Installed: $installed (BaoCode lists it after its next start)',
    );
  }
  if (weak) exitCode = 2;
}

/// Puts [files] in [root] (`<data>/extensions/`) as BaoCode's Install from
/// VSIX does (lib/extensions/theme_extensions.dart `install`): a folder of
/// its own, listed in `extensions.json` in place of an earlier version.
/// The running app reads that list when it starts.
Future<String> _install(
  Map<String, Object?> manifest,
  Map<String, List<int>> files,
  String root,
) async {
  final id = '${manifest['publisher']}.${manifest['name']}';
  final folderName = '$id-${manifest['version']}'.toLowerCase();
  final folder = p.join(root, folderName);
  for (final MapEntry(:key, :value) in files.entries) {
    final file = File(p.join(folder, key));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(value);
  }
  final listFile = File(p.join(root, 'extensions.json'));
  final list = listFile.existsSync()
      ? jsonDecode(await listFile.readAsString()) as List<Object?>
      : <Object?>[];
  for (final entry in list.toList()) {
    if (entry case {'identifier': {'id': final String old}}
        when old.toLowerCase() == id.toLowerCase()) {
      list.remove(entry);
      if (entry case {'location': {'path': final String path}}
          when !p.equals(path, folder) && Directory(path).existsSync()) {
        await Directory(path).delete(recursive: true);
      }
    }
  }
  list.add({
    'identifier': {'id': id},
    'version': manifest['version'],
    'location': {r'$mid': 1, 'path': folder, 'scheme': 'file'},
    'relativeLocation': folderName,
    'metadata': {
      'installedTimestamp': DateTime.now().millisecondsSinceEpoch,
      'source': 'vsix',
      'isPreReleaseVersion': false,
      'preRelease': false,
    },
  });
  final temp = File('${listFile.path}.tmp');
  await temp.writeAsString(jsonEncode(list));
  await temp.rename(listFile.path);
  return folder;
}

/// A theme with its `include` chain read in, as BaoCode reads it
/// (color_theme_data.dart `_loadColorTheme`): included first, then its own.
class _Theme {
  final colors = <String, String>{};
  final tokens = <Object?>[];
  final semantic = <String, Object?>{};
  bool semanticHighlighting = false;

  static _Theme load(String path) => _Theme().._read(path);

  void _read(String path) {
    final errors = <jsonc.ParseError>[];
    final theme = jsonc.parse(File(path).readAsStringSync(), errors);
    if (errors.isNotEmpty || theme is! Map<String, Object?>) {
      throw FormatException('Not a color theme: $path');
    }
    if (theme['include'] case final String include) {
      _read(p.join(p.dirname(path), include));
    }
    semanticHighlighting |= theme['semanticHighlighting'] == true;
    if (theme['colors'] case final Map<String, Object?> own) {
      for (final MapEntry(:key, :value) in own.entries) {
        if (value == 'default') {
          colors.remove(key);
        } else if (value is String) {
          colors[key] = value;
        }
      }
    }
    if (theme['tokenColors'] case final List<Object?> own) tokens.addAll(own);
    if (theme['semanticTokenColors'] case final Map<String, Object?> own) {
      semantic.addAll(own);
    }
  }
}

/// A token color rule (or semantic token style) with its colors recolored.
Object? _recolorRule(Object? rule, String Function(String) recolor) {
  if (rule is! Map<String, Object?>) return rule;
  final settings = rule['settings'];
  final target = settings is Map<String, Object?> ? settings : rule;
  final recolored = {
    for (final MapEntry(:key, :value) in target.entries)
      key: (key == 'foreground' || key == 'background') && value is String
          ? recolor(value)
          : value,
  };
  return identical(target, rule) ? recolored : {...rule, 'settings': recolored};
}

/// `#RGB`, `#RGBA`, `#RRGGBB` or `#RRGGBBAA`: opaque ARGB and the alpha
/// digits to keep.
({int rgb, String alpha})? _parse(String value) {
  if (!value.startsWith('#')) return null;
  var hex = value.substring(1);
  if (hex.length == 3 || hex.length == 4) {
    hex = [for (final c in hex.split('')) '$c$c'].join();
  }
  if (hex.length != 6 && hex.length != 8) return null;
  final rgb = int.tryParse(hex.substring(0, 6), radix: 16);
  if (rgb == null) return null;
  return (rgb: 0xFF000000 | rgb, alpha: hex.substring(6));
}

String _format(int argb, String alpha) =>
    '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}'
    '$alpha';

/// WCAG contrast of [fg] (blended by its alpha) over [bg].
double? _contrast(String? fg, String? bg) {
  final f = fg == null ? null : _parse(fg);
  final b = bg == null ? null : _parse(bg);
  if (f == null || b == null) return null;
  final a = f.alpha.isEmpty ? 1.0 : int.parse(f.alpha, radix: 16) / 255;
  int mix(int shift) {
    final over = f.rgb >> shift & 0xFF, under = b.rgb >> shift & 0xFF;
    return (over * a + under * (1 - a)).round();
  }

  final blended = 0xFF000000 | mix(16) << 16 | mix(8) << 8 | mix(0);
  return Contrast.ratioOfTones(
    ColorUtils.lstarFromArgb(blended),
    ColorUtils.lstarFromArgb(b.rgb),
  );
}

double _hueGap(double a, double b) {
  final d = (a - b).abs() % 360;
  return d > 180 ? 360 - d : d;
}

/// An extension name from [name]: its ASCII letters and digits, else a hash
/// of it (a name in Chinese), so the same name makes the same extension.
String _slug(String name) {
  final ascii = name
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (ascii.isNotEmpty) return ascii;
  var hash = 0x811c9dc5; // FNV-1a
  for (final byte in utf8.encode(name)) {
    hash = ((hash ^ byte) * 0x01000193) & 0xFFFFFFFF;
  }
  return 'theme-${hash.toRadixString(16)}';
}

Never _fail(String message) {
  stderr.writeln(message);
  exit(64);
}
