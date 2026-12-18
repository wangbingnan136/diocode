import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bao_remote/lsp_install.dart' show extractTar;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import 'package:path/path.dart' as p;

import '../../network/network_proxy_io.dart';
import '../../platform/data_dir.dart' show DataDirectory, writeBytesAtomically;
import 'plugin_directory_io.dart';
import 'plugin_icon.dart' show maxPluginIconBytes;
import 'plugin_manifest.dart';
import 'plugin_runtime_assets.dart';
import 'plugin_source.dart' show officialPluginsOwner, officialPluginsRepo;

PluginRuntimeAssets createPluginRuntimeAssets({
  String? kernelsDir,
  String? hostDirOverride,
}) => IoPluginRuntimeAssets(
  kernelsDir: kernelsDir,
  hostDirOverride: hostDirOverride,
);

/// Extracts bundled `assets/kernel_host/` artifacts into
/// `<kernelsDir>/.runtime/<version>/`, or reads directly from
/// `BAOCODE_KERNEL_HOST_DIR` during local development. The plugin catalog and
/// its icons are downloaded from the official plugins repository into
/// `<kernelsDir>/.catalog/`.
class IoPluginRuntimeAssets implements PluginRuntimeAssets {
  IoPluginRuntimeAssets({
    String? kernelsDir,
    this._hostDirOverride,
    AssetBundle? bundle,
    Map<String, String>? environment,
    HttpClient Function()? client,
    String? catalogBaseUrl,
  }) : _kernelsDirOverride = kernelsDir,
       _bundle = bundle ?? rootBundle,
       _environment = environment ?? Platform.environment,
       _client = client ?? _proxiedClient,
       _catalogBaseUrl = catalogBaseUrl ?? defaultCatalogBaseUrl;

  /// Where `catalog.json` and `<id>/<icon>` are downloaded from.
  static const defaultCatalogBaseUrl =
      'https://raw.githubusercontent.com/'
      '$officialPluginsOwner/$officialPluginsRepo/main';
  static const _downloadTimeout = Duration(seconds: 20);

  static HttpClient _proxiedClient() =>
      HttpClient()..findProxy = NetworkProxy.instance.findProxy;

  static const _requiredFiles = ['runner.js', 'sdk.js', 'acp.js'];
  static const _optionalFiles = ['catalog.json', 'bundled.tar.gz'];
  static const _iconExtensions = {'.svg', '.png', '.webp', '.jpg', '.jpeg'};
  static final _versionPattern = RegExp(r'^[A-Za-z0-9._-]+$');

  static bool _isValidVersion(String version) =>
      version.isNotEmpty &&
      version != '.' &&
      version != '..' &&
      _versionPattern.hasMatch(version);

  final String? _kernelsDirOverride;
  final String? _hostDirOverride;
  final AssetBundle _bundle;
  final Map<String, String> _environment;
  final HttpClient Function() _client;
  final String _catalogBaseUrl;

  Future<KernelHostRuntimePaths?>? _extracting;
  Future<String?>? _extractingIcons;

  String get _kernelsDir =>
      _kernelsDirOverride ?? DataDirectory.current.kernelsDir;

  String get _catalogDir => p.join(_kernelsDir, '.catalog');

  String? get _overrideDir {
    final explicit = _hostDirOverride?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final fromEnv = _environment[PluginRuntimeAssets.envOverrideKey]?.trim();
    if (fromEnv != null && fromEnv.isNotEmpty) return fromEnv;
    return null;
  }

  @override
  Future<KernelHostRuntimePaths?> ensureExtracted() =>
      _extracting ??= _ensureExtracted().catchError((Object error) {
        _extracting = null;
        throw error;
      });

  Future<KernelHostRuntimePaths?> _ensureExtracted() async {
    if (_overrideDir case final overrideDir?) {
      return _resolveOverride(overrideDir);
    }

    final versionRaw = await _tryLoadString(
      '${PluginRuntimeAssets.assetPrefix}/VERSION',
    );
    if (versionRaw == null) return null;
    final version = versionRaw.trim();
    if (!_isValidVersion(version)) {
      debugPrint('Invalid kernel host VERSION asset: "$version"');
      return null;
    }

    final runtimeRoot = p.join(_kernelsDir, '.runtime');
    final targetDir = p.join(runtimeRoot, version);
    final marker = File(p.join(targetDir, '.complete'));
    if (await marker.exists() && _allExist(targetDir, _requiredFiles)) {
      return _pathsFor(targetDir, version);
    }

    final stagingDir = Directory(
      p.join(
        runtimeRoot,
        '.staging-$pid-${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    try {
      await stagingDir.create(recursive: true);
      for (final name in _requiredFiles) {
        final bytes = await _tryLoadBytes(
          '${PluginRuntimeAssets.assetPrefix}/$name',
        );
        if (bytes == null) {
          debugPrint('Missing required kernel host asset: $name');
          return null;
        }
        await writeBytesAtomically(File(p.join(stagingDir.path, name)), bytes);
      }
      for (final name in _optionalFiles) {
        final bytes = await _tryLoadBytes(
          '${PluginRuntimeAssets.assetPrefix}/$name',
        );
        if (bytes != null) {
          await writeBytesAtomically(
            File(p.join(stagingDir.path, name)),
            bytes,
          );
        }
      }
      await writeBytesAtomically(
        File(p.join(stagingDir.path, '.complete')),
        utf8.encode(version),
      );

      final target = Directory(targetDir);
      if (await target.exists()) {
        await target.delete(recursive: true);
      }
      await stagingDir.rename(targetDir);
      unawaited(_pruneOldVersions(runtimeRoot, keep: version));
      return _pathsFor(targetDir, version);
    } finally {
      if (await stagingDir.exists()) {
        try {
          await stagingDir.delete(recursive: true);
        } on FileSystemException {
          // Best-effort cleanup.
        }
      }
    }
  }

  KernelHostRuntimePaths? _resolveOverride(String dir) {
    final normalized = p.normalize(dir);
    final builtRunner = p.join(normalized, 'runner.js');
    final builtSdk = p.join(normalized, 'sdk.js');
    final builtAcp = p.join(normalized, 'acp.js');
    if (File(builtRunner).existsSync() &&
        File(builtSdk).existsSync() &&
        File(builtAcp).existsSync()) {
      return _pathsFor(normalized, 'dev');
    }
    final srcRunner = p.join(normalized, 'host', 'src', 'runner.ts');
    final srcSdk = p.join(normalized, 'sdk', 'src', 'index.ts');
    final srcAcp = p.join(normalized, 'acp', 'src', 'index.ts');
    if (File(srcRunner).existsSync() &&
        File(srcSdk).existsSync() &&
        File(srcAcp).existsSync()) {
      final catalog = p.join(normalized, 'catalog.json');
      final archive = p.join(normalized, 'bundled.tar.gz');
      return KernelHostRuntimePaths(
        directory: normalized,
        version: 'dev-source',
        runnerPath: srcRunner,
        sdkPath: srcSdk,
        acpPath: srcAcp,
        catalogPath: File(catalog).existsSync() ? catalog : null,
        bundledArchivePath: File(archive).existsSync() ? archive : null,
      );
    }
    debugPrint('BAOCODE_KERNEL_HOST_DIR does not contain runner/sdk/acp: $dir');
    return null;
  }

  KernelHostRuntimePaths _pathsFor(String dir, String version) {
    final catalog = p.join(dir, 'catalog.json');
    final archive = p.join(dir, 'bundled.tar.gz');
    return KernelHostRuntimePaths(
      directory: dir,
      version: version,
      runnerPath: p.join(dir, 'runner.js'),
      sdkPath: p.join(dir, 'sdk.js'),
      acpPath: p.join(dir, 'acp.js'),
      catalogPath: File(catalog).existsSync() ? catalog : null,
      bundledArchivePath: File(archive).existsSync() ? archive : null,
    );
  }

  @override
  Future<List<CatalogEntry>> loadCatalog() async {
    try {
      if (_overrideDir case final overrideDir?) {
        final file = File(p.join(overrideDir, 'catalog.json'));
        if (await file.exists()) {
          return CatalogEntry.parseList(jsonDecode(await file.readAsString()));
        }
      }
      final cached = File(p.join(_catalogDir, 'catalog.json'));
      if (await cached.exists()) {
        return CatalogEntry.parseList(jsonDecode(await cached.readAsString()));
      }
    } on Object catch (error) {
      debugPrint('Could not load kernel plugin catalog: $error');
    }
    return const [];
  }

  @override
  Future<List<CatalogEntry>?> refreshCatalog() async {
    // A development host dir with its own catalog.json wins over the download.
    if (_overrideDir case final dir?
        when File(p.join(dir, 'catalog.json')).existsSync()) {
      return null;
    }
    final staging = Directory(
      '$_catalogDir.staging-$pid-${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      final raw = await _download('catalog.json');
      if (raw == null) return null;
      final entries = CatalogEntry.parseList(jsonDecode(utf8.decode(raw)));
      // Repeated ids share the same icon filenames and widget keys.
      if (entries.isEmpty ||
          entries.map((e) => e.id).toSet().length != entries.length) {
        return null;
      }
      await staging.create(recursive: true);
      await File(p.join(staging.path, 'catalog.json')).writeAsBytes(raw);
      await Future.wait([
        for (final entry in entries)
          if (entry.icon case final FilePluginIcon icon
              when KernelPluginManifest.idPattern.hasMatch(entry.id))
            _downloadIcons(entry.id, icon, staging.path),
      ]);
      await replacePluginDirectory(staging.path, _catalogDir);
      _extractingIcons = null; // the icon dir may have only just appeared
      return entries;
    } on Object catch (error) {
      debugPrint('Could not refresh kernel plugin catalog: $error');
      return null;
    } finally {
      await deleteTemporaryPluginDirectory(staging);
    }
  }

  /// Saves [icon] (and its dark variant) of plugin [id] into [dir] as
  /// `<id>.<ext>` / `<id>-dark.<ext>`, skipping any that fail or are too big.
  Future<void> _downloadIcons(
    String id,
    FilePluginIcon icon,
    String dir,
  ) async {
    for (final (path, suffix) in [
      (icon.path, ''),
      if (icon.darkRelativePath case final dark?) (dark, '-dark'),
    ]) {
      final rel = p.posix.normalize(path.replaceAll('\\', '/'));
      final ext = p.posix.extension(rel).toLowerCase();
      if (p.posix.isAbsolute(rel) ||
          rel.startsWith('..') ||
          !_iconExtensions.contains(ext)) {
        continue;
      }
      final bytes = await _download('$id/$rel', limit: maxPluginIconBytes);
      if (bytes == null || bytes.isEmpty) {
        continue;
      }
      await File(p.join(dir, '$id$suffix$ext')).writeAsBytes(bytes);
    }
  }

  /// GETs [path] under the catalog base URL; null on any failure.
  Future<List<int>?> _download(
    String path, {
    int limit = 4 * 1024 * 1024,
  }) async {
    final client = _client()..connectionTimeout = _downloadTimeout;
    try {
      final request = await client
          .getUrl(Uri.parse('$_catalogBaseUrl/$path'))
          .timeout(_downloadTimeout);
      request.headers.set(HttpHeaders.userAgentHeader, 'baocode-ide');
      final response = await request.close().timeout(_downloadTimeout);
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength > limit) {
        return null;
      }
      // Chunked and compressed responses need a limit while reading as well.
      final bytes = BytesBuilder(copy: false);
      await response
          .forEach((chunk) {
            if (bytes.length + chunk.length > limit) {
              throw const FormatException('Plugin catalog download too large.');
            }
            bytes.add(chunk);
          })
          .timeout(_downloadTimeout);
      return bytes.takeBytes();
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<String?> ensureCatalogIcons() =>
      _extractingIcons ??= _ensureCatalogIcons().catchError((Object error) {
        _extractingIcons = null;
        debugPrint('Could not extract catalog plugin icons: $error');
        return null;
      });

  Future<String?> _ensureCatalogIcons() async {
    final iconsRoot = p.join(_kernelsDir, '.runtime', 'icons');

    if (_overrideDir case final overrideDir?) {
      final pluginsDir = Directory(p.join(overrideDir, 'plugins'));
      if (await pluginsDir.exists()) {
        final devDir = p.join(iconsRoot, 'dev-source');
        await _stageIconsFromPluginsDir(pluginsDir.path, devDir);
        return devDir;
      }
      final archiveFile = File(p.join(overrideDir, 'bundled.tar.gz'));
      if (await archiveFile.exists()) {
        final devDir = p.join(iconsRoot, 'dev');
        await _stageIconsFromArchive(await archiveFile.readAsBytes(), devDir);
        return devDir;
      }
    }

    final downloaded = Directory(_catalogDir);
    return await downloaded.exists() ? downloaded.path : null;
  }

  Future<void> _stageIconsFromArchive(
    List<int> archiveBytes,
    String targetDir,
  ) async {
    final parent = Directory(p.dirname(targetDir));
    await parent.create(recursive: true);
    final unpackDir = Directory(
      p.join(
        parent.path,
        '.icons-unpack-$pid-${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    try {
      await unpackDir.create(recursive: true);
      await extractTar(gzip.decode(archiveBytes), unpackDir.path);
      await _stageIconsFromPluginsDir(unpackDir.path, targetDir);
    } finally {
      if (await unpackDir.exists()) {
        try {
          await unpackDir.delete(recursive: true);
        } on FileSystemException {
          // Best-effort cleanup.
        }
      }
    }
  }

  Future<void> _stageIconsFromPluginsDir(
    String pluginsDir,
    String targetDir,
  ) async {
    final parent = Directory(p.dirname(targetDir));
    await parent.create(recursive: true);
    final stagingDir = Directory(
      p.join(
        parent.path,
        '.staging-$pid-${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    try {
      await stagingDir.create(recursive: true);
      final root = Directory(pluginsDir);
      final realRoot = root.resolveSymbolicLinksSync();
      await for (final entry in root.list(followLinks: false)) {
        if (entry is! Directory) continue;
        final id = p.basename(entry.path);
        if (!KernelPluginManifest.idPattern.hasMatch(id)) continue;
        for (final ext in _iconExtensions) {
          await _copyIconIfValid(
            entry.path,
            realRoot,
            'icon$ext',
            p.join(stagingDir.path, '$id$ext'),
          );
          await _copyIconIfValid(
            entry.path,
            realRoot,
            'icon-dark$ext',
            p.join(stagingDir.path, '$id-dark$ext'),
          );
        }
      }
      await writeBytesAtomically(
        File(p.join(stagingDir.path, '.complete')),
        utf8.encode('1'),
      );
      final target = Directory(targetDir);
      if (await target.exists()) {
        await target.delete(recursive: true);
      }
      await stagingDir.rename(targetDir);
    } finally {
      if (await stagingDir.exists()) {
        try {
          await stagingDir.delete(recursive: true);
        } on FileSystemException {
          // Best-effort cleanup.
        }
      }
    }
  }

  Future<void> _copyIconIfValid(
    String pluginDir,
    String realRoot,
    String sourceName,
    String destPath,
  ) async {
    final iconFile = File(p.join(pluginDir, sourceName));
    try {
      if (FileSystemEntity.isLinkSync(iconFile.path)) return;
      final stat = await FileStat.stat(iconFile.path);
      if (stat.type != FileSystemEntityType.file) return;
      if (stat.size <= 0 || stat.size > maxPluginIconBytes) return;
      final realFile = iconFile.resolveSymbolicLinksSync();
      if (!p.isWithin(realRoot, realFile)) return;
      await iconFile.copy(destPath);
    } on FileSystemException {
      // Skip unreadable or missing icon files.
    }
  }

  @override
  Future<void> extractBundledPlugin(String id, String destDir) async {
    if (!KernelPluginManifest.idPattern.hasMatch(id)) {
      throw FormatException('Invalid bundled plugin id: "$id".');
    }

    if (_overrideDir case final overrideDir?) {
      final devSource = Directory(p.join(overrideDir, 'plugins', id));
      if (await devSource.exists()) {
        await _copyFiltered(devSource, Directory(destDir));
        return;
      }
    }

    List<int>? archiveBytes;
    final extracted = await ensureExtracted();
    if (extracted?.bundledArchivePath case final archivePath?) {
      final file = File(archivePath);
      if (await file.exists()) {
        archiveBytes = await file.readAsBytes();
      }
    }
    archiveBytes ??= await _tryLoadBytes(
      '${PluginRuntimeAssets.assetPrefix}/bundled.tar.gz',
    );
    if (archiveBytes == null) {
      throw StateError('Bundled plugins archive is not available.');
    }

    final parent = Directory(p.dirname(destDir));
    await parent.create(recursive: true);
    final unpackDir = Directory(
      p.join(
        parent.path,
        '.bundled-unpack-$pid-${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    try {
      await unpackDir.create(recursive: true);
      final tarBytes = gzip.decode(archiveBytes);
      await extractTar(tarBytes, unpackDir.path);
      final pluginDir = Directory(p.join(unpackDir.path, id));
      if (!p.isWithin(
            p.normalize(unpackDir.path),
            p.normalize(pluginDir.path),
          ) ||
          !await pluginDir.exists()) {
        throw StateError('Bundled plugin "$id" was not found in archive.');
      }
      final dest = Directory(destDir);
      if (await dest.exists()) {
        await dest.delete(recursive: true);
      }
      await pluginDir.rename(destDir);
    } finally {
      if (await unpackDir.exists()) {
        try {
          await unpackDir.delete(recursive: true);
        } on FileSystemException {
          // Best-effort cleanup.
        }
      }
    }
  }

  Future<void> _copyFiltered(Directory source, Directory dest) async {
    await dest.create(recursive: true);
    await for (final entity in source.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (name == 'node_modules' ||
          name == 'test' ||
          name == 'dist' ||
          name == '.DS_Store' ||
          name.contains('.test.')) {
        continue;
      }
      final targetPath = p.join(dest.path, name);
      if (entity is Directory) {
        await _copyFiltered(entity, Directory(targetPath));
      } else if (entity is File) {
        await entity.copy(targetPath);
      }
    }
  }

  bool _allExist(String dir, List<String> names) =>
      names.every((name) => File(p.join(dir, name)).existsSync());

  Future<String?> _tryLoadString(String key) async {
    try {
      return await _bundle.loadString(key, cache: false);
    } on Object {
      return null;
    }
  }

  Future<List<int>?> _tryLoadBytes(String key) async {
    try {
      final data = await _bundle.load(key);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } on Object {
      return null;
    }
  }

  Future<void> _pruneOldVersions(
    String runtimeRoot, {
    required String keep,
  }) async {
    final dir = Directory(runtimeRoot);
    if (!await dir.exists()) return;
    await for (final entry in dir.list(followLinks: false)) {
      if (entry is! Directory) continue;
      final name = p.basename(entry.path);
      if (name == keep ||
          name == 'icons' ||
          name.startsWith('.staging-') ||
          name.startsWith('.icons-unpack-')) {
        continue;
      }
      try {
        await entry.delete(recursive: true);
      } on FileSystemException {
        // Leave in place if another process still holds it open.
      }
    }
  }
}
