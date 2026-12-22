// Makes a DioCode (BaoCode) theme: Bao Dark, Bao Light or both with their
// hues moved to an image's or to the colors given, and the image, if any, as
// the window's background (`bao.background`, see
// lib/theme/theme_background.dart), packed as a .vsix. Every color keeps its
// tone (lightness), so text contrast stays the base theme's; only hue and
// chroma change.
//
//   dart .claude/skills/diocode-theme/make_theme.dart [image]
//       [--name "Theme Name"] [--mode auto|dark|light|both]
//       [--accent '#RRGGBB'] [--neutral '#RRGGBB']
//       [--set 'color.id=#RRGGBB,...'] [--tint 0..1]
//       [--out DIR] [--install DATA_DIR]
//
// Without an image, --name and --accent are needed; auto is then dark.
// --neutral: the color the greys lean to, as strongly as it is vivid.
// --set: workbench colors given outright, for one mode.
// --tint: how much the side bar's color covers the image; the conversations
// cover half of what it leaves. By default the least that keeps text legible.
// --install: also put it in that data folder's extensions/, as its Install
// from VSIX does; DioCode lists it after its next start.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:bao_editor/monaco/vs/base/common/json.dart' as jsonc;
import 'package:baocode/extensions/theme_extension_store.dart';
import 'package:image/image.dart' as img;
import 'package:material_color_utilities/material_color_utilities.dart';
import 'package:path/path.dart' as p;

const _usage =
    'Usage: dart .claude/skills/diocode-theme/make_theme.dart [image] '
    "[--name NAME] [--mode auto|dark|light|both] [--accent '#RRGGBB'] "
    "[--neutral '#RRGGBB'] [--set 'color.id=#RRGGBB,...'] [--tint 0..1] "
    '[--out DIR] [--install DATA_DIR]\n'
    'Without an image, --name and --accent are needed; --set takes one mode.';

const _options = {
  'name', 'mode', 'accent', 'neutral', 'set', 'tint', 'out', 'install', //
};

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

/// WCAG AA for text.
const _aa = 4.5;

/// How much of the image text must be legible over. Not all of it: a few
/// bright specks would otherwise hide the whole image.
const _legibleShare = 0.95;

Future<void> main(List<String> args) async {
  String? image;
  final opts = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    if (args[i].startsWith('--')) {
      final option = args[i].substring(2);
      if (!_options.contains(option) || i + 1 >= args.length) _fail(_usage);
      opts[option] = args[++i];
    } else if (image == null) {
      image = args[i];
    } else {
      _fail(_usage);
    }
  }
  final mode = opts['mode'] ?? 'auto';
  final tint = double.tryParse(opts['tint'] ?? '0');
  if (!const {'auto', 'dark', 'light', 'both'}.contains(mode) ||
      tint == null ||
      !(tint >= 0 && tint <= 1) ||
      opts['name']?.trim().isEmpty == true ||
      (image == null && (opts['name'] == null || opts['accent'] == null)) ||
      (mode == 'both' && opts['set'] != null)) {
    _fail(_usage);
  }
  int? given(String option) => switch (opts[option]) {
    null => null,
    final hex => _parse(hex)?.rgb ?? _fail('Not a #RRGGBB color: $hex'),
  };
  final overrides = {
    for (final entry in opts['set']?.split(',') ?? const <String>[])
      if (entry.split('=') case [final id, final color]
          when id.trim().isNotEmpty && _parse(color.trim()) != null)
        id.trim(): color.trim()
      else
        '': _fail('Not a color.id=#RRGGBB: $entry'),
  };

  final picture = image == null ? null : await _Picture.read(image);
  // The greys lean to the image's main color; the accent is its first vivid
  // one (the main color is often a dull sky or wall).
  final accentArgb =
      given('accent') ??
      picture!.seeds.firstWhere(
        (seed) => Hct.fromInt(seed).chroma >= 30,
        orElse: () => picture.seeds.first,
      );
  final neutral = given('neutral');
  final mood = Hct.fromInt(neutral ?? picture?.seeds.first ?? accentArgb);
  // A hint of the main color in the greys, less for a muted one; as asked
  // when asked, short of no longer being greys.
  final greys = Hct.from(
    mood.hue,
    neutral != null ? math.min(16, mood.chroma) : math.min(6, mood.chroma / 4),
    50,
  );
  final name = opts['name'] ?? p.basenameWithoutExtension(image!);
  final modes = switch (mode) {
    'both' => const [true, false],
    'auto' => [picture == null || picture.meanTone <= 60],
    _ => [mode == 'dark'],
  };

  // The report: what was picked, and the text contrast against Bao's.
  if (picture != null) {
    stdout.writeln(
      'Image mean tone: ${picture.meanTone.toStringAsFixed(1)}\n'
      'Accent candidates (best first, share of the image):',
    );
    final total = picture.counts.values.fold(0, (a, b) => a + b);
    for (final seed in picture.seeds) {
      final share = 100 * (picture.counts[seed] ?? 0) / total;
      final hct = Hct.fromInt(seed);
      stdout.writeln(
        '  ${_format(seed, '')}  hue ${hct.hue.round()}, '
        'chroma ${hct.chroma.round()}, ${share.toStringAsFixed(1)}%',
      );
    }
  }
  stdout
    ..writeln('Greys lean to: ${_format(mood.toInt(), '')}')
    ..writeln(
      'Accent used: ${_format(accentArgb, '')}'
      '${opts['accent'] != null ? ' (--accent)' : ''}',
    );

  const json = JsonEncoder.withIndent('\t');
  final themes = <Map<String, String>>[];
  final files = <String, List<int>>{'themes/background.jpg': ?picture?.jpeg};
  var weak = false;
  for (final dark in modes) {
    final type = dark ? 'dark' : 'light';
    final label = modes.length == 1 ? name : '$name ${dark ? 'Dark' : 'Light'}';
    final base = _Theme.load(
      p.join(
        _root,
        'packages/bao_editor/assets/textmate/themes/theme-bao/themes',
        'bao-$type-color-theme.json',
      ),
    );
    final recolor = _recolorer(base, Hct.fromInt(accentArgb), greys);
    final colors = {
      for (final MapEntry(:key, :value) in base.colors.entries)
        key: recolor(value, key),
      ...overrides,
    };
    stdout.writeln('\n$label ($type)');
    weak |= !_reportContrast(base.colors, colors);
    final cover = picture == null
        ? null
        : opts['tint'] != null
        ? tint
        : picture.leastTint(colors);
    if (picture != null) weak |= !picture.reportLegible(colors, cover!);
    for (final id in const [
      'sideBar.background',
      'editor.background',
      'foreground',
      'button.background',
      'focusBorder',
    ]) {
      stdout.writeln('  $id: ${colors[id]}');
    }
    files['themes/$type.json'] = utf8.encode(
      json.convert({
        r'$schema': 'vscode://schemas/color-theme',
        'name': label,
        'type': type,
        if (base.semanticHighlighting) 'semanticHighlighting': true,
        'colors': colors,
        'tokenColors': [
          for (final rule in base.tokens) _recolorRule(rule, recolor),
        ],
        'semanticTokenColors': {
          for (final MapEntry(:key, :value) in base.semantic.entries)
            key: value is String
                ? recolor(value)
                : _recolorRule(value, recolor),
        },
        if (cover != null)
          'bao.background': {'image': './background.jpg', 'tint': cover},
      }),
    );
    themes.add({
      'label': label,
      'uiTheme': dark ? 'vs-dark' : 'vs',
      'path': './themes/$type.json',
    });
  }

  // A pair is an extension of its own: in place of the single theme of its
  // name, it would take away the theme in use, and DioCode would then write
  // its default over the user's setting.
  final slug = _slug(name) + (modes.length == 1 ? '' : '-both');
  final manifest = {
    'name': slug,
    'displayName': name,
    'publisher': 'baocode-image',
    // A new version each time: a folder DioCode has not loaded, so a theme
    // made again under the same name shows its new colors.
    'version': '1.0.${DateTime.now().millisecondsSinceEpoch ~/ 1000}',
    'description':
        'Bao with accent ${_format(accentArgb, '')}'
        '${image == null ? '' : ', made from ${p.basename(image)}'}.',
    'engines': {'vscode': '^1.70.0'},
    'categories': ['Themes'],
    'contributes': {'themes': themes},
  };
  files['package.json'] = utf8.encode(json.convert(manifest));
  final archive = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    archive.addFile(ArchiveFile.bytes('extension/$key', value));
  }
  final outDir =
      opts['out'] ?? p.join(Directory.systemTemp.path, 'diocode-themes');
  final vsix = File(p.join(outDir, '$slug.vsix'));
  await vsix.parent.create(recursive: true);
  await vsix.writeAsBytes(ZipEncoder().encodeBytes(archive));
  stdout.writeln('\nVSIX: ${vsix.path}');
  if (weak) {
    exitCode = 2;
    return;
  }
  if (opts['install'] case final dataDir?) {
    final store = ThemeExtensionStore(p.join(dataDir, 'extensions'));
    final installed = await store.install(vsix.path);
    stdout.writeln(
      'Installed: ${installed.location} (DioCode lists it after its next start)',
    );
  }
}

/// Moves colors to the theme's hues: greys to [greys]', [base]'s accent to
/// [accent], the others towards [accent]. `key` is a workbench color's id,
/// empty for syntax colors (never swapped for the accent).
String Function(String value, [String key]) _recolorer(
  _Theme base,
  Hct accent,
  Hct greys,
) {
  final baseAccent = Hct.fromInt(
    _parse(base.colors['button.background']!)!.rgb,
  );
  // The accent as strong as Bao's, unless the one asked for is more muted.
  final accentChromaCap = math.max(accent.chroma, 24.0);
  return (value, [key = '']) {
    final color = _parse(value);
    if (color == null) return value;
    final hct = Hct.fromInt(color.rgb);
    final int out;
    if (hct.chroma < 10) {
      out = Hct.from(greys.hue, greys.chroma, hct.tone).toInt();
    } else if (key.isNotEmpty &&
        !_semantic.hasMatch(key) &&
        _hueGap(hct.hue, baseAccent.hue) < 30) {
      final chroma = math.min(hct.chroma, accentChromaCap);
      out = Hct.from(accent.hue, chroma, hct.tone).toInt();
    } else {
      out = Blend.harmonize(color.rgb, accent.toInt());
    }
    return _format(out, color.alpha);
  };
}

/// Prints the contrast of text on the surfaces' own colors (the IDE, menus,
/// a theme with no image), [before] to [after]; whether it stays AA.
bool _reportContrast(Map<String, String> before, Map<String, String> after) {
  stdout.writeln('  Contrast on plain color (Bao -> new; AA is >= $_aa):');
  var fine = true;
  for (final (fg, bg) in const [
    ('foreground', 'editor.background'),
    ('foreground', 'sideBar.background'),
    ('descriptionForeground', 'sideBar.background'),
    ('editor.foreground', 'editor.background'),
    ('button.foreground', 'button.background'),
    ('textLink.foreground', 'editor.background'),
  ]) {
    final was = _contrast(before[fg], before[bg]);
    final now = _contrast(after[fg], after[bg]);
    if (was == null || now == null) continue;
    final low = now < _aa && was >= _aa;
    if (low) fine = false;
    stdout.writeln(
      '    $fg on $bg: ${was.toStringAsFixed(2)} -> '
      '${now.toStringAsFixed(2)}${low ? '  LOW' : ''}',
    );
  }
  return fine;
}

/// The image: what the colors are picked from, and what text lies over.
class _Picture {
  _Picture._(this.jpeg, this.counts, this.seeds, this.meanTone, this._areas);

  static Future<_Picture> read(String path) async {
    final decoded = img.decodeImage(await File(path).readAsBytes());
    if (decoded == null) _fail('Not an image this can read: $path');
    // Upright: a phone photo's EXIF.
    final upright = img.bakeOrientation(decoded);
    final jpeg = img.encodeJpg(
      math.max(upright.width, upright.height) > 2560
          ? img.copyResize(
              upright,
              width: upright.width >= upright.height ? 2560 : null,
              height: upright.width < upright.height ? 2560 : null,
            )
          : upright,
      quality: 90,
    );
    final rgba = upright.convert(format: img.Format.uint8, numChannels: 4);
    final small = rgba.width > 128 ? img.copyResize(rgba, width: 128) : rgba;
    int argb(img.Pixel px) =>
        0xFF000000 | px.r.toInt() << 16 | px.g.toInt() << 8 | px.b.toInt();
    final pixels = [
      for (final px in small)
        if (px.a > 127) argb(px),
    ];
    if (pixels.isEmpty) _fail('The image is fully transparent.');
    final counts = (await QuantizerCelebi().quantize(pixels, 128)).colorToCount;
    return _Picture._(
      jpeg,
      counts,
      Score.score(counts, desired: 4),
      pixels.map(ColorUtils.lstarFromArgb).reduce((a, b) => a + b) /
          pixels.length,
      // As the JPEG shows them: transparent ones too.
      [
        [for (final px in small) argb(px)],
        [
          for (final px in small)
            if (px.x < small.width / 4) argb(px),
        ],
      ],
    );
  }

  /// The background: at most 2560 pixels a side.
  final List<int> jpeg;
  final Map<int, int> counts;

  /// The accent candidates, best first.
  final List<int> seeds;
  final double meanTone;

  /// The whole image, and its left quarter, where the side bar is: a bright
  /// spot there is little of the image and much of the side bar.
  final List<List<int>> _areas;

  /// The least tint, in steps of 0.05 from 0.35, with every text legible.
  double leastTint(Map<String, String> colors) {
    for (var step = 7; step < 19; step++) {
      final tint = step / 20;
      if (_legible(colors, tint).every((text) => text.share >= _legibleShare)) {
        return tint;
      }
    }
    return 0.95;
  }

  /// Prints how much of the image each text is legible over; whether that is
  /// enough of it.
  bool reportLegible(Map<String, String> colors, double tint) {
    stdout.writeln(
      '  Tint $tint; share of the image with text at AA over it '
      '(>= ${(100 * _legibleShare).round()}%):',
    );
    var fine = true;
    for (final (:text, :share) in _legible(colors, tint)) {
      final low = share < _legibleShare;
      if (low) fine = false;
      stdout.writeln(
        '    $text: ${(100 * share).toStringAsFixed(1)}%${low ? '  LOW' : ''}',
      );
    }
    return fine;
  }

  /// The text on the see-through surfaces, each with the share of the image
  /// it has AA contrast over, in the worse of [_areas].
  Iterable<({String text, double share})> _legible(
    Map<String, String> colors,
    double tint,
  ) sync* {
    // As AppColors (lib/theme/app_theme.dart) covers the image.
    final conversation = 1 - (1 - tint) / 2;
    for (final (fg, bg, cover) in [
      ('foreground', 'sideBar.background', tint),
      ('descriptionForeground', 'sideBar.background', tint),
      ('editor.foreground', 'editor.background', conversation),
      ('descriptionForeground', 'editor.background', conversation),
      ('textLink.foreground', 'editor.background', conversation),
    ]) {
      final text = _parse(colors[fg]!)!, surface = _parse(colors[bg]!)!.rgb;
      yield (
        text: '$fg on $bg',
        share: _areas
            .map(
              (area) =>
                  area
                      .where(
                        (pixel) =>
                            _ratio(text, _blend(surface, cover, pixel)) >= _aa,
                      )
                      .length /
                  area.length,
            )
            .reduce(math.min),
      );
    }
  }
}

/// A theme with its `include` chain read in, as DioCode reads it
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
  if (!RegExp(r'^#[0-9a-fA-F]+$').hasMatch(value)) return null;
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

/// WCAG contrast of [fg] over [bg]; null for a color missing.
double? _contrast(String? fg, String? bg) {
  final f = fg == null ? null : _parse(fg);
  final b = bg == null ? null : _parse(bg);
  return f == null || b == null ? null : _ratio(f, b.rgb);
}

/// WCAG contrast of [text] (blended by its alpha) over [under].
double _ratio(({int rgb, String alpha}) text, int under) {
  final alpha = text.alpha.isEmpty
      ? 1.0
      : int.parse(text.alpha, radix: 16) / 255;
  return Contrast.ratioOfTones(
    ColorUtils.lstarFromArgb(_blend(text.rgb, alpha, under)),
    ColorUtils.lstarFromArgb(under),
  );
}

/// [over] at [alpha] over the opaque [under].
int _blend(int over, double alpha, int under) {
  int mix(int shift) =>
      ((over >> shift & 0xFF) * alpha + (under >> shift & 0xFF) * (1 - alpha))
          .round();
  return 0xFF000000 | mix(16) << 16 | mix(8) << 8 | mix(0);
}

double _hueGap(double a, double b) {
  final d = (a - b).abs() % 360;
  return d > 180 ? 360 - d : d;
}

/// An extension name from [name]: its letters and digits, or a hash of it
/// when it is not all ASCII (two Chinese names may share their digits), so
/// the same name makes the same extension and another name another.
String _slug(String name) {
  final ascii = name
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (ascii.isNotEmpty && name.codeUnits.every((c) => c < 128)) return ascii;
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
