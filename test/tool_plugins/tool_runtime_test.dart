import 'dart:convert';
import 'dart:io';

import 'package:bao_remote/lsp_install.dart'
    show CommandResult, CommandRunner, ProcessCommandRunner;
import 'package:bao_remote/protocol.dart' show RemotePlatform;
import 'package:baocode/tool_plugins/tool_runtime_io.dart';
import 'package:baocode/tool_plugins/tool_spec.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _asset = 'rtk-aarch64-apple-darwin.tar.gz';

/// Runs what is asked for real (`chmod`), but for the download's
/// `--version`, which is answered with [version] (null: it does not run).
class _Runner implements CommandRunner {
  String? version = '1.4.0';
  void Function()? onVersion;

  @override
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    if (arguments.length == 1 && arguments.single == '--version') {
      onVersion?.call();
      return switch (version) {
        final version? => CommandResult(0, stdout: 'rtk $version\n'),
        null => const CommandResult(126),
      };
    }
    return const ProcessCommandRunner().run(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
  }
}

void main() {
  late Directory temp;
  late HttpServer server;
  late _Runner runner;
  late DateTime now;
  late List<int> archive;
  String? checksum;
  final requests = <String>[];

  // The tests' own stands in for every server: here a real one is asked.
  final overrides = HttpOverrides.current;
  setUpAll(() => HttpOverrides.global = null);
  tearDownAll(() => HttpOverrides.global = overrides);

  /// The release upstream has: an archive whose `rtk` holds [contents].
  Future<void> release(String contents) async {
    final folder = await Directory(
      p.join(temp.path, 'release-${requests.length}-${contents.hashCode}'),
    ).create();
    await File(p.join(folder.path, 'rtk')).writeAsString(contents);
    final file = p.join(folder.path, _asset);
    final packed = await Process.run('tar', [
      '-czf',
      file,
      '-C',
      folder.path,
      'rtk',
    ]);
    expect(packed.exitCode, 0, reason: '${packed.stderr}');
    archive = await File(file).readAsBytes();
    checksum = crypto.sha256.convert(archive).toString();
  }

  // As the catalog would have it, but for where its releases are: here.
  IoToolRuntime runtime() => IoToolRuntime(
    'rtk',
    ToolSpec(
      binary: 'rtk',
      base: 'http://127.0.0.1:${server.port}',
      assets: const {'darwin-arm64': _asset},
    ),
    root: p.join(temp.path, 'rtk'),
    client: HttpClient.new,
    runner: runner,
    platform: () => const RemotePlatform('darwin', 'arm64'),
    now: () => now,
  );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('rtk_runtime_test');
    runner = _Runner();
    now = DateTime(2026, 12, 18, 9);
    requests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final name = request.uri.pathSegments.last;
      requests.add(name);
      if (name == 'checksums.txt') {
        request.response.write('$checksum  $_asset\n');
      } else if (name == _asset) {
        request.response.add(archive);
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
    await release('one');
  });

  tearDown(() async {
    await server.close(force: true);
    await temp.delete(recursive: true);
  });

  test('takes up upstream\'s release, checked against its checksum', () async {
    final rtk = runtime();
    expect(rtk.folder, isNull);
    expect(rtk.version, isNull);

    var told = 0;
    rtk.addListener(() => told++);
    await rtk.follow();

    final executable = File(p.join(temp.path, 'rtk', 'bin', 'rtk'));
    expect(rtk.error, isNull);
    expect(rtk.downloading, isFalse);
    expect(rtk.folder, executable.parent.path);
    expect(rtk.version, '1.4.0');
    expect(await executable.readAsString(), 'one');
    expect(executable.statSync().modeString(), contains('x'));
    expect(told, greaterThan(0));
    // Nothing of the download is left beside it.
    expect(
      Directory(p.join(temp.path, 'rtk'))
          .listSync()
          .map((entry) => p.basename(entry.path)),
      unorderedEquals(['bin', 'installed.json']),
    );

    // Kept for the app's next run.
    final again = runtime();
    expect(again.folder, executable.parent.path);
    expect(again.version, '1.4.0');
  });

  test('looks upstream once a day, and takes a new release then', () async {
    final rtk = runtime();
    await rtk.follow();
    expect(requests, ['checksums.txt', _asset]);

    // The same day: not looked at.
    requests.clear();
    now = now.add(const Duration(hours: 23));
    await rtk.follow();
    expect(requests, isEmpty);

    // The next: looked at, the same release, nothing downloaded.
    now = now.add(const Duration(hours: 2));
    await rtk.follow();
    expect(requests, ['checksums.txt']);
    expect(rtk.version, '1.4.0');

    // A new one since.
    requests.clear();
    await release('two');
    runner.version = '1.5.0';
    now = now.add(const Duration(days: 1, minutes: 1));
    await rtk.follow();
    expect(requests, ['checksums.txt', _asset]);
    expect(rtk.error, isNull);
    expect(rtk.version, '1.5.0');
    expect(
      await File(p.join(temp.path, 'rtk', 'bin', 'rtk')).readAsString(),
      'two',
    );
  });

  test('a download that is not what its checksum says is left', () async {
    final rtk = runtime();
    await rtk.follow();
    await release('two');
    checksum = 'a' * 64;
    now = now.add(const Duration(days: 2));

    await rtk.follow();

    expect(rtk.error, contains('checksum'));
    expect(rtk.downloading, isFalse);
    // The one kept stays, and upstream is looked at again the next time.
    expect(rtk.version, '1.4.0');
    expect(
      await File(p.join(temp.path, 'rtk', 'bin', 'rtk')).readAsString(),
      'one',
    );
    requests.clear();
    await rtk.follow();
    expect(requests, isNotEmpty);
  });

  test('one that does not run here is not taken up', () async {
    runner.version = null;
    final rtk = runtime();

    await rtk.follow();

    expect(rtk.folder, isNull);
    expect(rtk.error, contains('does not run'));
    expect(
      File(p.join(temp.path, 'rtk', 'installed.json')).existsSync(),
      isFalse,
    );
  });

  test('upstream out of reach: an error, the one kept still there', () async {
    final rtk = runtime();
    await rtk.follow();
    await server.close(force: true);
    now = now.add(const Duration(days: 2));

    await rtk.follow();

    expect(rtk.error, isNotNull);
    expect(rtk.version, '1.4.0');
    expect(
      jsonDecode(
        await File(p.join(temp.path, 'rtk', 'installed.json')).readAsString(),
      ),
      containsPair('version', '1.4.0'),
    );
  });

  test(
    'turning the tool off during validation leaves the old release intact',
    () async {
      final tool = runtime();
      await tool.follow();
      now = now.add(const Duration(days: 2));
      await release('two');
      runner.version = '1.5.0';
      runner.onVersion = tool.cancel;
      await tool.follow();
      expect(tool.version, '1.4.0');
      expect(tool.downloading, isFalse);
      expect(await File(p.join(tool.folder!, 'rtk')).readAsString(), 'one');
      runner.onVersion = null;
      await tool.follow();
      expect(tool.version, '1.5.0');
    },
  );

  test(
    'switching release sources does not reuse a cached binary or its timestamp',
    () async {
      await runtime().follow();
      final record = File(p.join(temp.path, 'rtk', 'installed.json'));
      final saved = jsonDecode(await record.readAsString()) as Map;
      saved['base'] = 'https://github.com/old/old/releases/latest/download';
      await record.writeAsString(jsonEncode(saved));
      requests.clear();
      final tool = runtime();
      expect(tool.folder, isNull);
      await tool.follow();
      expect(requests, ['checksums.txt', _asset]);
      expect(tool.version, '1.4.0');
    },
  );

  test('an invalid local record is not a working tool', () async {
    final rtk = runtime();
    await rtk.follow();
    final record = File(p.join(temp.path, 'rtk', 'installed.json'));
    await record.writeAsString(
      jsonEncode({'version': 17, 'checked': 1000000000000000}),
    );
    final again = runtime();
    expect(again.folder, isNull);
    expect(again.version, isNull);
    await again.follow();
    expect(again.version, '1.4.0');
  });

  test('a platform upstream has no release for: said, nothing asked', () async {
    final rtk = IoToolRuntime(
      'rtk',
      ToolSpec(
        binary: 'rtk',
        base: 'http://127.0.0.1:${server.port}',
        assets: const {'darwin-arm64': _asset},
      ),
      root: p.join(temp.path, 'rtk'),
      client: HttpClient.new,
      runner: runner,
      platform: () => const RemotePlatform('linux', 'riscv64'),
      now: () => now,
    );

    await rtk.follow();

    expect(rtk.error, contains('no release for linux-riscv64'));
    expect(rtk.folder, isNull);
    expect(requests, isEmpty);
  });
}
