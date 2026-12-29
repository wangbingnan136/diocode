import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../util/json.dart';
import 'mcp_manager.dart';

/// What the MCP servers said of themselves last time, in a file each: how
/// they greeted (`greetings`, by the protocol version they were asked in) and
/// their `tools`. Kept only to be quicker: whatever goes wrong with a file,
/// its server is asked as if it were new.
class McpMemory {
  McpMemory(String base, String cwd, List<String> roots, this._environment)
    : _base = base,
      folder = p.join(base, _digest([cwd, roots]));

  static String _digest(Object value) =>
      sha256.convert(utf8.encode(jsonEncode(value))).toString();

  final String _base;
  final String folder;
  final Map<String, String> _environment;

  bool _isSharedRemote(McpServer server) {
    if (server.scope != 'user') return false;
    final type = server.type;
    if (type != 'http' && type != 'streamable-http' && type != 'sse') {
      return false;
    }
    final uri = server.urlIn(_environment);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    final host = uri.host.toLowerCase();
    return host.isNotEmpty &&
        host != 'localhost' &&
        host != '127.0.0.1' &&
        host != '::1' &&
        !host.endsWith('.localhost');
  }

  File _fileOf(McpServer server) => File(
    p.join(
      _isSharedRemote(server) ? p.join(_base, 'global') : folder,
      '${mcpNormalize(server.name)}.json',
    ),
  );

  /// One set up another way since (its command, address or token) is not the
  /// one remembered. A hash, as the setup may hold secrets.
  String _setupOf(McpServer server) => _digest([
    server.name,
    server.scope,
    server.config,
    McpManager.expandEnv(jsonEncode(server.config), _environment),
  ]);

  Future<Map<String, Object?>> read(McpServer server) async {
    try {
      final said = asMap(jsonDecode(await _fileOf(server).readAsString()));
      return said['setup'] == _setupOf(server) ? said : const {};
    } on Object {
      return const {};
    }
  }

  Future<void> write(McpServer server, Map<String, Object?> said) async {
    final file = _fileOf(server);
    final path = file.path;
    // Renamed over it: another conversation may be reading.
    final temp = File('$path.${DateTime.now().microsecondsSinceEpoch}.tmp');
    try {
      await file.parent.create(recursive: true);
      await temp.writeAsString(
        jsonEncode({...said, 'setup': _setupOf(server)}),
      );
      await temp.rename(path);
    } on FileSystemException {
      await temp.delete().then<void>((_) {}, onError: (_) {});
    }
  }
}
