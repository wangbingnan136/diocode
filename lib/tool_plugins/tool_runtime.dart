import 'package:flutter/foundation.dart';

import 'tool_runtime_stub.dart'
    if (dart.library.io) 'tool_runtime_io.dart'
    as platform;
import 'tool_spec.dart';

/// The version in the JSON file [path] of the app's data folder; null where
/// there is none.
String? keptVersion(String path) => platform.keptVersion(path);

/// A tool of the plugins catalog as the app keeps it: its upstream's latest
/// release under `<data>/tools/<id>/bin/`, followed as new ones come.
abstract class ToolRuntime extends ChangeNotifier {
  ToolRuntime();

  /// The one of the tool [id], kept as [spec] says.
  factory ToolRuntime.of(String id, ToolSpec spec) =>
      platform.createToolRuntime(id, spec);

  /// The folder its executable is in, once one is kept.
  String? get folder;

  /// The version kept (`1.4.0`), if any.
  String? get version;

  /// Whether a release is being downloaded.
  bool get downloading;

  /// Why the last look upstream failed, if it did.
  String? get error;

  /// Takes up its upstream's latest release unless it is the one kept;
  /// upstream is looked at once a day at most.
  Future<void> follow();

  /// [follow], and the day need not be over.
  Future<void> followNow() => follow();

  /// Stops a pending install when this tool is disabled or replaced.
  void cancel() {}
}
