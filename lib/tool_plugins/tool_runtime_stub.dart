import 'tool_runtime.dart';
import 'tool_spec.dart';

ToolRuntime createToolRuntime(String id, ToolSpec spec) => _NoToolRuntime();

String? keptVersion(String path) => null;

/// Where there are no files or processes (the web): none kept.
class _NoToolRuntime extends ToolRuntime {
  @override
  String? get folder => null;

  @override
  String? get version => null;

  @override
  bool get downloading => false;

  @override
  String? get error => null;

  @override
  Future<void> follow() async {}
}
