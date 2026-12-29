import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:bao_remote/local.dart' show machinePlatform;
import 'package:bao_remote/lsp_install.dart'
    show
        CommandResult,
        CommandRunner,
        ProcessCommandRunner,
        makeExecutable,
        unpackDownload;
import 'package:bao_remote/protocol.dart' show RemotePlatform;
import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;

import '../kernel/plugins/bun_runtime.dart' show BunRuntime;
import '../network/network_proxy_io.dart';
import '../platform/data_dir.dart' show DataDirectory, writeFileAtomically;
import 'tool_runtime.dart';
import 'tool_spec.dart';

ToolRuntime createToolRuntime(String id, ToolSpec spec) =>
    IoToolRuntime(id, spec);

String? keptVersion(String path) {
  try {
    final file = File(p.join(DataDirectory.current.path, path));
    final json = jsonDecode(file.readAsStringSync());
    return json is Map ? json['version'] as String? : null;
  } on Object {
    return null;
  }
}

// On its own, so that what goes to the isolate is the bytes alone.
Future<String> _sha256Aside(List<int> bytes) =>
    Isolate.run(() => crypto.sha256.convert(bytes).toString());

/// Desktop [ToolRuntime]: `<data>/tools/<id>/bin/<binary>`, and beside it
/// `installed.json` (the release's checksum and version, and when upstream
/// was last looked at).
class IoToolRuntime extends ToolRuntime {
  IoToolRuntime(
    this.id,
    this.spec, {
    this._root,
    HttpClient Function()? client,
    CommandRunner? runner,
    RemotePlatform Function()? platform,
    DateTime Function()? now,
    this.every = const Duration(days: 1),
    this.timeout = const Duration(seconds: 30),
    this.versionTimeout = const Duration(seconds: 30),
  }) : _client = client ?? _proxiedClient,
       _runner = runner ?? const ProcessCommandRunner(),
       _platform = platform ?? machinePlatform,
       _now = now ?? DateTime.now;

  static HttpClient _proxiedClient() =>
      HttpClient()..findProxy = NetworkProxy.instance.findProxy;

  final String id;
  final ToolSpec spec;
  final String? _root;
  final HttpClient Function() _client;
  final CommandRunner _runner;
  final RemotePlatform Function() _platform;
  final DateTime Function() _now;

  /// How long upstream is not looked at again after a look that went well.
  final Duration every;
  final Duration timeout;
  final Duration versionTimeout;

  String get root => _root ?? p.join(DataDirectory.current.path, 'tools', id);
  File get _recordFile => File(p.join(root, 'installed.json'));
  String get _name =>
      _platform().os == 'win' ? '${spec.binary}.exe' : spec.binary;

  // One place whatever the version: a session started before a new release
  // was taken up finds that one there too.
  File get _executable => File(p.join(root, 'bin', _name));

  static final _digest = RegExp(r'^[0-9a-f]{64}$');
  Map<String, Object?>? _record;
  Map<String, Object?> get _kept => _record ??= _read();

  Map<String, Object?> _read() {
    try {
      final json = jsonDecode(_recordFile.readAsStringSync());
      if (json is! Map ||
          json['version'] is! String ||
          (json['version'] as String).trim().isEmpty ||
          json['sha256'] is! String ||
          !_digest.hasMatch(json['sha256'] as String) ||
          json['base'] != spec.base ||
          json['asset'] != spec.assetFor(_platform()) ||
          json['binary'] != _name) {
        return {};
      }
      return json.cast<String, Object?>();
    } on Object {
      return {};
    }
  }

  @override
  String? get folder {
    if (_kept.isEmpty) return null;
    final executable = _executable;
    return FileSystemEntity.typeSync(executable.path, followLinks: false) ==
            FileSystemEntityType.file
        ? executable.parent.path
        : null;
  }

  @override
  String? get version => folder == null ? null : _kept['version'] as String?;

  @override
  bool get downloading => _downloading;
  bool _downloading = false;

  @override
  String? get error => _error;
  String? _error;

  Future<void>? _following;
  HttpClient? _activeClient;
  void Function()? _cancelVersion;
  int _generation = 0;

  @override
  void cancel() {
    _generation++;
    _following = null;
    _activeClient?.close(force: true);
    _activeClient = null;
    _cancelVersion?.call();
    _cancelVersion = null;
    _downloading = false;
    _error = null;
  }

  @override
  Future<void> follow() {
    final generation = _generation;
    return _following ??= _follow(generation).whenComplete(() {
      if (generation == _generation) _following = null;
    });
  }

  @override
  Future<void> followNow() {
    _record = {..._kept}..remove('checked');
    return follow();
  }

  Future<void> _follow(int generation) async {
    // A replacement can use the same directory. An older download must not
    // run its executable or overwrite what the replacement installed.
    bool cancelled() => generation != _generation;
    final platform = _platform();
    final asset = spec.assetFor(platform);
    if (asset == null) {
      _error = '$id has no release for $platform.';
      notifyListeners();
      return;
    }
    final checked = _kept['checked'];
    final now = _now().millisecondsSinceEpoch;
    if (folder != null &&
        checked is int &&
        checked <= now &&
        checked > now - every.inMilliseconds) {
      return;
    }
    Directory? staging;
    try {
      final sums = BunRuntime.parseShaSums(
        utf8.decode(
          await _fetch('${spec.base}/${spec.checksums}', limit: 1024 * 1024),
        ),
      );
      if (cancelled()) return;
      final expected = sums[asset];
      if (expected == null) {
        throw StateError('The checksums of $id have no $asset.');
      }
      // Another release than the one kept: its file is not the same.
      if (folder == null || _kept['sha256'] != expected) {
        _downloading = true;
        _error = null;
        notifyListeners();
        if (cancelled()) return;
        final bytes = await _fetch('${spec.base}/$asset');
        final actual = await _sha256Aside(bytes);
        if (cancelled()) return;
        if (actual != expected) {
          throw StateError('The download of $id does not match its checksum.');
        }
        final directory = await Directory(root).create(recursive: true);
        staging = await directory.createTemp('.staging-');
        final archive = File(p.join(staging.path, asset));
        await archive.writeAsBytes(bytes, flush: true);
        await unpackDownload(archive.path, runner: _runner);
        final staged = File(p.join(staging.path, _name));
        if (cancelled()) return;
        if (FileSystemEntity.typeSync(staged.path, followLinks: false) !=
            FileSystemEntityType.file) {
          throw StateError('The download of $id has no $_name in it.');
        }
        await makeExecutable(
          [staged.path],
          runner: _runner,
          windows: platform.os == 'win',
        );
        // One that does not run here is not taken up: every command of a
        // session would fail on it.
        if (cancelled()) return;
        final version = await _versionOf(staged.path, cancelled);
        if (cancelled()) return;
        if (version == null) {
          throw StateError('The $id downloaded does not run on this machine.');
        }
        await _executable.parent.create(recursive: true);
        // shortcut: Windows does not rename over an executable that is
        // running, so there a new release waits for no session to use it;
        // put each in a folder of its own if that never comes.
        if (cancelled()) return;
        await staged.rename(_executable.path);
        _record = {
          'base': spec.base,
          'asset': asset,
          'binary': _name,
          'sha256': expected,
          'version': version,
        };
      }
      _record = {..._kept, 'checked': _now().millisecondsSinceEpoch};
      await writeFileAtomically(_recordFile, jsonEncode(_record));
      if (!cancelled()) _error = null;
    } on Object catch (error) {
      if (cancelled()) return;
      _error = switch (error) {
        StateError(:final message) => message,
        _ => 'Could not download $id ($error).',
      };
    } finally {
      if (staging != null) {
        try {
          await staging.delete(recursive: true);
        } on FileSystemException {
          // Temporary files can still be locked on Windows.
        }
      }
      if (!cancelled()) {
        _downloading = false;
        notifyListeners();
      }
    }
  }

  /// `tool 1.4.0` as [executable] prints it for `--version`: `1.4.0`; null
  /// if it does not run.
  Future<String?> _versionOf(
    String executable,
    bool Function() cancelled,
  ) async {
    try {
      final result = _runner is ProcessCommandRunner
          ? await _probeVersion(executable, cancelled)
          : await _runner
                .run(executable, const ['--version'])
                .timeout(versionTimeout);
      if (result == null || result.exitCode != 0) return null;
      final line = result.stdout.trim().split('\n').first.trim();
      return line.isEmpty ? null : line.split(RegExp(r'\s+')).last;
    } on Object {
      return null;
    }
  }

  /// A timeout on Process.run alone would leave the probe running. Include
  /// the output stream in the deadline: a child can inherit the pipe.
  Future<CommandResult?> _probeVersion(
    String executable,
    bool Function() cancelled,
  ) async {
    final process = await Process.start(executable, const ['--version']);
    final output = BytesBuilder(copy: false);
    final done = Completer<void>();
    var stopped = false;
    void stop() {
      if (stopped) return;
      stopped = true;
      process.kill(ProcessSignal.sigkill);
      if (!done.isCompleted) done.complete();
    }

    final stdout = process.stdout.listen(
      (bytes) {
        if (output.length + bytes.length > 16 * 1024) {
          stop();
        } else if (!stopped) {
          output.add(bytes);
        }
      },
      onError: (Object _) => stop(),
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
    );
    final stderr = process.stderr.listen((_) {}, onError: (Object _) => stop());
    final timer = Timer(versionTimeout, stop);
    try {
      if (cancelled()) {
        stop();
      } else {
        _cancelVersion = stop;
      }
      unawaited(process.stdin.close().catchError((Object _) {}));
      final code = await process.exitCode;
      if (code != 0) return null;
      await done.future;
      if (stopped || cancelled()) return null;
      return CommandResult(
        code,
        stdout: utf8.decode(output.takeBytes(), allowMalformed: true),
      );
    } finally {
      timer.cancel();
      if (!cancelled()) _cancelVersion = null;
      await stdout.cancel();
      await stderr.cancel();
    }
  }

  /// Release archives use the same size limit as remote plugin downloads.
  Future<List<int>> _fetch(String url, {int limit = 256 * 1024 * 1024}) async {
    final client = _client()..connectionTimeout = timeout;
    _activeClient = client;
    try {
      final initial = Uri.parse(url);
      var current = initial;
      for (var hop = 0; hop <= 5; hop++) {
        final request = await client.getUrl(current).timeout(timeout);
        request.followRedirects = false;
        final response = await request.close().timeout(timeout);
        if (response.isRedirect) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location == null || location.isEmpty) {
            throw const HttpException('Missing download redirect.');
          }
          final next = current.resolve(location);
          // GitHub releases redirect to signed asset URLs. Never follow
          // an arbitrary origin or pass the signed query into an error.
          final assetHost =
              next.scheme == 'https' &&
              !next.hasPort &&
              next.host.endsWith('.githubusercontent.com');
          if (next.userInfo.isNotEmpty ||
              (next.origin != initial.origin && !assetHost)) {
            throw const HttpException('Untrusted download redirect.');
          }
          await response.drain<void>().timeout(timeout);
          current = next;
          continue;
        }
        if (response.statusCode != HttpStatus.ok) {
          throw HttpException('HTTP ${response.statusCode}', uri: initial);
        }
        if (response.contentLength > limit) {
          throw StateError('Download exceeds size limit.');
        }
        final builder = BytesBuilder(copy: false);
        // The idle timeout applies to each chunk, so slow downloads that
        // are still progressing can finish.
        await for (final chunk in response.timeout(timeout)) {
          if (builder.length + chunk.length > limit) {
            throw StateError('Download exceeds size limit.');
          }
          builder.add(chunk);
        }
        return builder.takeBytes();
      }
      throw const HttpException('Too many download redirects.');
    } finally {
      if (identical(client, _activeClient)) _activeClient = null;
      client.close(force: true);
    }
  }
}
