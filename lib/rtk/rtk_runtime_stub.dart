import 'rtk_runtime.dart';

RtkRuntime createRtkRuntime() => _NoRtkRuntime();

/// Where there are no files or processes (the web): none kept.
class _NoRtkRuntime extends RtkRuntime {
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
