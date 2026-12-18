import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;

/// Builds `assets/kernel_host/` from `kernels/`:
/// - `runner.js` (`kernels/host/src/runner.ts`)
/// - `sdk.js` (`kernels/sdk/src/index.ts`)
/// - `acp.js` (`kernels/acp/src/index.ts`, with `@baocode/kernel-sdk` external)
/// - `VERSION` (first 16 hex chars of SHA-256 over the three outputs above)
///
/// The plugins themselves live in the baocode-plugins repository and are
/// downloaded by the app, not bundled.
///
/// Usage:
///   dart run tool/bundle_kernel_host.dart [--check] [--bun /path/to/bun]
Future<void> main(List<String> args) async {
  var checkOnly = false;
  String? bunOverride;
  String? rootOverride;

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    switch (arg) {
      case '--check':
        checkOnly = true;
      case '--bun':
        if (i + 1 >= args.length) {
          stderr.writeln('Missing value for --bun.');
          exitCode = 2;
          return;
        }
        bunOverride = args[++i];
      case '--root':
        if (i + 1 >= args.length) {
          stderr.writeln('Missing value for --root.');
          exitCode = 2;
          return;
        }
        rootOverride = args[++i];
      case '--help' || '-h':
        stdout.writeln(
          'Usage: dart run tool/bundle_kernel_host.dart '
          '[--check] [--bun /path/to/bun] [--root /path/to/repo]',
        );
        return;
      default:
        if (arg.startsWith('--bun=')) {
          bunOverride = arg.substring('--bun='.length);
        } else if (arg.startsWith('--root=')) {
          rootOverride = arg.substring('--root='.length);
        } else {
          stderr.writeln('Unknown argument: $arg');
          exitCode = 2;
          return;
        }
    }
  }

  final root = rootOverride != null
      ? p.normalize(p.absolute(rootOverride))
      : _findRepoRoot();
  final kernelsDir = p.join(root, 'kernels');
  final outDir = p.join(root, 'assets', 'kernel_host');

  if (!Directory(kernelsDir).existsSync()) {
    stderr.writeln('kernels/ directory not found at $kernelsDir');
    exitCode = 1;
    return;
  }

  final bun = _findBun(bunOverride);
  if (bun == null) {
    stderr.writeln(
      'Could not find bun executable. Pass --bun /path/to/bun or install Bun.',
    );
    exitCode = 1;
    return;
  }

  final tempDir = Directory.systemTemp.createTempSync('baocode-kernel-host-');
  try {
    await _bunBuild(
      bun,
      entry: p.join(kernelsDir, 'host', 'src', 'runner.ts'),
      outfile: p.join(tempDir.path, 'runner.js'),
      externals: const ['@baocode/kernel-sdk', '@baocode/kernel-acp'],
      workingDirectory: kernelsDir,
    );
    await _bunBuild(
      bun,
      entry: p.join(kernelsDir, 'sdk', 'src', 'index.ts'),
      outfile: p.join(tempDir.path, 'sdk.js'),
      externals: const [],
      workingDirectory: kernelsDir,
    );
    await _bunBuild(
      bun,
      entry: p.join(kernelsDir, 'acp', 'src', 'index.ts'),
      outfile: p.join(tempDir.path, 'acp.js'),
      externals: const ['@baocode/kernel-sdk'],
      workingDirectory: kernelsDir,
    );

    const payloadFiles = ['acp.js', 'runner.js', 'sdk.js'];
    final hashInput = BytesBuilder(copy: false);
    final outputs = <String, Uint8List>{};
    for (final name in payloadFiles) {
      final bytes = File(p.join(tempDir.path, name)).readAsBytesSync();
      outputs[name] = bytes;
      hashInput
        ..add(utf8.encode(name))
        ..addByte(0)
        ..add(utf8.encode('${bytes.length}'))
        ..addByte(0)
        ..add(bytes);
    }
    final version = '${crypto.sha256.convert(hashInput.takeBytes())}'.substring(
      0,
      16,
    );
    outputs['VERSION'] = Uint8List.fromList(utf8.encode('$version\n'));

    if (checkOnly) {
      final diffs = _diffOutputs(outDir, outputs);
      if (diffs.isEmpty) {
        stdout.writeln('assets/kernel_host/ is up to date ($version).');
        return;
      }
      stderr.writeln('assets/kernel_host/ is out of date:');
      for (final diff in diffs) {
        stderr.writeln('  - $diff');
      }
      stderr.writeln('Run: dart run tool/bundle_kernel_host.dart');
      exitCode = 1;
      return;
    }

    _writeOutputsAtomically(outDir, outputs);
    final totalBytes = outputs.values.fold<int>(0, (sum, b) => sum + b.length);
    stdout.writeln(
      'Bundled assets/kernel_host/ ($version, ${_formatBytes(totalBytes)}).',
    );
  } finally {
    try {
      tempDir.deleteSync(recursive: true);
    } on FileSystemException {
      // Best-effort cleanup.
    }
  }
}

Future<void> _bunBuild(
  String bun, {
  required String entry,
  required String outfile,
  required List<String> externals,
  required String workingDirectory,
}) async {
  if (!File(entry).existsSync()) {
    throw StateError('Missing entrypoint: $entry');
  }
  final args = [
    'build',
    '--target=bun',
    '--outfile=$outfile',
    for (final ext in externals) ...['--external', ext],
    entry,
  ];
  final result = await Process.run(
    bun,
    args,
    workingDirectory: workingDirectory,
  );
  if (result.exitCode != 0) {
    throw StateError(
      'bun build failed for $entry:\n${result.stdout}\n${result.stderr}'.trim(),
    );
  }
}

List<String> _diffOutputs(String outDir, Map<String, Uint8List> expected) {
  final diffs = <String>[];
  final dir = Directory(outDir);
  if (!dir.existsSync()) {
    return ['directory $outDir does not exist'];
  }
  for (final MapEntry(:key, :value) in expected.entries) {
    final file = File(p.join(outDir, key));
    if (!file.existsSync()) {
      diffs.add('missing $key');
      continue;
    }
    final actual = file.readAsBytesSync();
    if (!_bytesEqual(actual, value)) {
      diffs.add(
        'changed $key (existing ${actual.length} B, built ${value.length} B)',
      );
    }
  }
  for (final entity in dir.listSync(followLinks: false)) {
    final name = p.basename(entity.path);
    if (name == '.DS_Store' || name.endsWith('.tmp')) continue;
    if (!expected.containsKey(name)) {
      diffs.add('unexpected $name');
    }
  }
  return diffs;
}

void _writeOutputsAtomically(String outDir, Map<String, Uint8List> outputs) {
  final dir = Directory(outDir);
  dir.createSync(recursive: true);
  for (final MapEntry(:key, :value) in outputs.entries) {
    final target = File(p.join(outDir, key));
    final tmp = File(p.join(outDir, '$key.$pid.tmp'));
    try {
      tmp.writeAsBytesSync(value, flush: true);
      tmp.renameSync(target.path);
    } finally {
      if (tmp.existsSync()) tmp.deleteSync();
    }
  }
  for (final entity in dir.listSync(followLinks: false)) {
    final name = p.basename(entity.path);
    if (name == '.DS_Store' || outputs.containsKey(name)) continue;
    entity.deleteSync(recursive: true);
  }
}

bool _bytesEqual(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String _findRepoRoot() {
  for (var dir = Directory.current.path, i = 0; i < 8; i++) {
    if (File(p.join(dir, 'pubspec.yaml')).existsSync() &&
        Directory(p.join(dir, 'lib', 'kernel')).existsSync()) {
      return dir;
    }
    final parent = p.dirname(dir);
    if (parent == dir) break;
    dir = parent;
  }
  return Directory.current.path;
}

String? _findBun(String? override) {
  final isWindows = Platform.isWindows;
  final name = isWindows ? 'bun.exe' : 'bun';
  final env = Platform.environment;
  final home = env['HOME'] ?? env['USERPROFILE'] ?? '';
  final sep = isWindows ? ';' : ':';
  final candidates = [
    if (override != null && override.trim().isNotEmpty) override.trim(),
    if (env['BUN'] case final b? when b.trim().isNotEmpty) b.trim(),
    for (final dir in (env['PATH'] ?? env['Path'] ?? '').split(sep))
      if (dir.trim().isNotEmpty) p.join(dir.trim(), name),
    if (env['BUN_INSTALL'] case final bi? when bi.trim().isNotEmpty)
      p.join(bi.trim(), 'bin', name),
    if (home.isNotEmpty) p.join(home, '.bun', 'bin', name),
    if (!isWindows) ...['/opt/homebrew/bin/bun', '/usr/local/bin/bun'],
  ];
  for (final candidate in candidates) {
    if (File(candidate).existsSync()) return candidate;
  }
  return null;
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
}
