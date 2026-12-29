// Where an installed plugin is updated from, and how the app hears of a
// newer version.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baocode/kernel/plugins/kernel_plugin_manager.dart';
import 'package:baocode/kernel/plugins/kernel_plugin_manager_io.dart';
import 'package:baocode/kernel/plugins/plugin_installer.dart';
import 'package:baocode/kernel/plugins/plugin_runtime_assets.dart';
import 'package:baocode/models/secret_store.dart';
import 'package:baocode/settings/user_settings.dart';
import 'package:baocode/update/update_settings.dart';
import 'package:baocode/update/version.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _repo = 'github:$officialPluginsOwner/$officialPluginsRepo';

class _FakeBun extends BunRuntime {
  @override
  BunInstall? get current => null;
  @override
  bool get downloading => false;
  @override
  double get progress => 0;
  @override
  String? get error => null;
  @override
  String? configuredPath;
  @override
  Future<BunInstall?> detect() async => null;
  @override
  Future<BunInstall> ensureInstalled({
    void Function(double progress)? onProgress,
  }) => Future.error(StateError('unused'));
  @override
  Future<BunInstall> download({void Function(double progress)? onProgress}) =>
      ensureInstalled();
}

/// A catalog that downloads, of Codex and Gemini.
class _FakeAssets implements PluginRuntimeAssets {
  static const entries = [
    CatalogEntry(
      id: 'codex',
      name: '@baocode/kernel-codex',
      label: 'Codex',
      description: '',
      source: '$_repo/codex',
    ),
    CatalogEntry(
      id: 'gemini',
      name: '@baocode/kernel-gemini',
      label: 'Gemini',
      description: '',
      source: '$_repo/gemini',
    ),
    CatalogEntry(
      id: 'quick',
      name: '',
      label: 'Quick',
      description: '',
      source: '',
      type: CatalogEntryType.addon,
      addon: {'kernel': 'codex', 'source': 'https://github.com/someone/quick'},
    ),
  ];

  @override
  Future<List<CatalogEntry>> loadCatalog() async => entries;
  @override
  Future<List<CatalogEntry>?> refreshCatalog() async => entries;
  @override
  Future<String?> ensureCatalogIcons() async => null;
  @override
  Future<KernelHostRuntimePaths?> ensureExtracted() async => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeInstaller extends PluginInstaller {
  _FakeInstaller(String kernelsDir, _FakeBun bun, this.latest)
    : super(
        kernelsDir: kernelsDir,
        bunRuntime: bun,
        runtimeAssets: _FakeAssets(),
        environment: () async => const {},
      );

  /// By the source asked; one not here fails.
  final Map<String, String> latest;
  final List<String> installs = [];

  @override
  Future<String> fetchLatestVersion(GitHubPluginSource source) async =>
      latest[source.canonical] ??
      (throw const PluginInstallException('offline'));

  @override
  Future<PluginInstallResult> install(
    PluginSource source, {
    void Function(String stage, double? progress)? onProgress,
    Future<void> Function(String stagedDir, KernelPluginManifest manifest)?
    verifyStaged,
    Future<void> Function(String id)? beforeReplace,
    bool enabled = true,
  }) async {
    installs.add(source.canonical);
    final id = source.canonical.split('/').last;
    return PluginInstallResult(
      record: _record(id, latest[source.canonical]!, source.canonical),
      installDir: p.join(installedRoot, id),
    );
  }
}

InstalledPluginRecord _record(
  String id,
  String version,
  String source, {
  String? linkedPath,
}) => InstalledPluginRecord(
  id: id,
  name: '@baocode/kernel-$id',
  version: version,
  source: source,
  enabled: true,
  linkedPath: linkedPath,
  installedAt: DateTime.utc(2026),
  manifest: KernelPluginManifest(
    id: id,
    name: '@baocode/kernel-$id',
    version: version,
    label: id,
    description: '',
    entry: 'index.ts',
  ),
);

void main() {
  final previousOverrides = HttpOverrides.current;
  setUpAll(() => HttpOverrides.global = null);
  tearDownAll(() => HttpOverrides.global = previousOverrides);

  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync('plugin-updates-'));
  tearDown(() => temp.deleteSync(recursive: true));

  Future<(IoKernelPluginManager, _FakeInstaller)> start(
    List<InstalledPluginRecord> installed, {
    Map<String, String> latest = const {},
    UserSettings? settings,
  }) async {
    final kernels = p.join(temp.path, 'kernels');
    Directory(kernels).createSync();
    File(p.join(kernels, 'installed.json')).writeAsStringSync(
      jsonEncode({
        'version': 1,
        'plugins': [for (final record in installed) record.toJson()],
      }),
    );
    final bun = _FakeBun();
    final installer = _FakeInstaller(kernels, bun, latest);
    final manager = IoKernelPluginManager(
      settings: settings,
      secrets: MemorySecretStore(),
      bun: bun,
      kernelsDir: kernels,
      logsDir: p.join(temp.path, 'logs'),
      runtimeAssets: _FakeAssets(),
      installer: installer,
      environment: () async => const {},
    );
    addTearDown(() async {
      await manager.disposeAll();
      manager.dispose();
      bun.dispose();
    });
    await manager.initialize();
    // The look for newer versions follows the start by itself.
    await pumpEventQueue();
    return (manager, installer);
  }

  test('a plugin from upstream, its app or a folder follows the catalog; one '
      'of a source chosen on purpose keeps it', () async {
    final cases = {
      '$_repo/codex': '$_repo/codex',
      'github:baocode-dev/baocode/kernels/plugins/codex': '$_repo/codex',
      'bundled:codex': '$_repo/codex',
      'file:/tmp/dev/codex': '$_repo/codex',
      'github:baocode-dev/baocode/kernels/plugins/codex#dev':
          'github:baocode-dev/baocode/kernels/plugins/codex#dev',
      'github:alice/codex': 'github:alice/codex',
      'npm:@alice/codex': 'npm:@alice/codex',
    };
    for (final MapEntry(key: source, value: from) in cases.entries) {
      final (manager, _) = await start([_record('codex', '0.1.0', source)]);
      expect(manager.updateSourceOf('codex')?.canonical, from, reason: source);
    }

    // Not in the catalog, or worked on in place: nothing else to follow.
    final (manager, _) = await start([
      _record('mine', '0.1.0', 'file:/tmp/mine'),
      _record('gemini', '0.1.0', 'file:/tmp/g', linkedPath: '/tmp/g'),
    ]);
    expect(manager.updateSourceOf('mine')?.canonical, 'file:/tmp/mine');
    expect(manager.updateSourceOf('gemini'), isNull);
  });

  test('a newer version is told of until it is installed', () async {
    final (manager, installer) = await start(
      [
        _record('codex', '0.2.9', 'file:/tmp/dev/codex'),
        _record('gemini', '0.1.0', '$_repo/gemini'),
      ],
      latest: {'$_repo/codex': '0.2.13', '$_repo/gemini': '0.1.0'},
    );
    expect(manager.updateOf('codex'), '0.2.13');
    expect(manager.updateOf('gemini'), isNull);
    expect(manager.latestVersionOf('gemini'), '0.1.0');
    expect(manager.updateCount, 1);

    await manager.update('codex');
    expect(installer.installs, ['$_repo/codex']);
    expect(manager.installedById('codex')?.source, '$_repo/codex');
    expect(manager.updateCount, 0);
  });

  test('the catalog\'s add-ons are asked for theirs too', () async {
    final (manager, _) = await start(
      [],
      latest: {'github:someone/quick': '0.4.2'},
    );
    expect(manager.updateSourceOf('quick')?.canonical, 'github:someone/quick');
    expect(manager.latestVersionOf('quick'), '0.4.2');
    // Which one is here is not the manager's to know.
    expect(manager.updateCount, 0);
    expect(manager.updateSourceOf('unknown'), isNull);
  });

  test('switching a plugin source drops the previous update offer', () async {
    final (manager, _) = await start(
      [_record('codex', '0.2.9', '$_repo/codex')],
      latest: {'$_repo/codex': '0.2.13', 'github:alice/codex': '0.1.0'},
    );
    expect(manager.updateCount, 1);
    await manager.install(PluginSource.parse('github:alice/codex'));
    expect(manager.latestVersionOf('codex'), isNull);
    expect(manager.updateCount, 0);
  });

  test('looks by itself only where the app does for its own updates', () async {
    final settings = UserSettings(p.join(temp.path, 'settings.json'));
    await settings.update(UpdateMode.settingKey, UpdateMode.manual.value);
    final (manager, _) = await start(
      [_record('codex', '0.2.9', '$_repo/codex')],
      latest: {'$_repo/codex': '0.2.13'},
      settings: settings,
    );
    expect(manager.updateCount, 0);
    await manager.checkUpdate('codex');
    expect(manager.updateCount, 1);
  });

  test('one that cannot be asked leaves the others told', () async {
    final (manager, _) = await start(
      [
        _record('codex', '0.2.9', '$_repo/codex'),
        _record('gemini', '0.1.0', '$_repo/gemini'),
      ],
      latest: {'$_repo/gemini': '0.2.0'},
    );
    expect(manager.latestVersionOf('codex'), isNull);
    expect(manager.updateOf('gemini'), '0.2.0');
    await expectLater(
      manager.checkUpdate('codex'),
      throwsA(isA<PluginInstallException>()),
    );
  });

  test('reads the version its repository has, unless this app is too old '
      'for it', () async {
    final asked = <String>[];
    final packages = {
      '/me/plugins/HEAD/codex/package.json': {'version': '0.3.0'},
      '/me/plugins/dev/codex/package.json': {
        'version': '0.4.0',
        'baocode': {'minAppVersion': '0.10.0'},
      },
      '/me/plugin/HEAD/package.json': {
        'version': '0.5.0',
        'baocode': {'minAppVersion': '0.10.1'},
      },
    };
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      asked.add(request.uri.path);
      final package = packages[request.uri.path];
      request.response.statusCode = package == null ? 404 : 200;
      if (package != null) request.response.write(jsonEncode(package));
      unawaited(request.response.close());
    });
    final installer = PluginInstaller(
      kernelsDir: temp.path,
      bunRuntime: _FakeBun(),
      runtimeAssets: _FakeAssets(),
      client: HttpClient.new,
      githubRawBaseUrl: 'http://127.0.0.1:${server.port}',
      appVersion: AppVersion.parse('0.10.0+58'),
    );
    Future<String> latest(String source) => installer.fetchLatestVersion(
      PluginSource.parse(source) as GitHubPluginSource,
    );

    expect(await latest('github:me/plugins/codex'), '0.3.0');
    expect(await latest('github:me/plugins/codex#dev'), '0.4.0');
    await expectLater(
      latest('github:me/plugin'),
      throwsA(
        isA<PluginInstallException>().having(
          (error) => error.message,
          'message',
          contains('requires DioCode 0.10.1'),
        ),
      ),
    );
    await expectLater(
      latest('github:me/gone'),
      throwsA(isA<PluginInstallException>()),
    );
    expect(asked, [...packages.keys, '/me/gone/HEAD/package.json']);
  });
}
