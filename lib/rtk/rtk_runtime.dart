import 'package:flutter/foundation.dart';

import 'rtk_runtime_stub.dart'
    if (dart.library.io) 'rtk_runtime_io.dart'
    as platform;

/// RTK (github.com/rtk-ai/rtk: a command line that condenses what commands
/// print before an agent reads it) as the app keeps it: its upstream's
/// latest release under `<data>/tools/rtk/bin/`, followed as new ones come.
abstract class RtkRuntime extends ChangeNotifier {
  static final RtkRuntime instance = platform.createRtkRuntime();

  /// Where the files of its upstream's latest release (not a prerelease)
  /// are downloaded from.
  static const latest =
      'https://github.com/rtk-ai/rtk/releases/latest/download';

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

  /// The release's file for [os] (`darwin`, `linux`, `win`) and [arch]
  /// (`arm64`, `x64`), as mason names them; null where upstream has none.
  static String? assetNameFor({
    required String os,
    required String arch,
    String? libc,
  }) => switch ((os, arch)) {
    ('darwin', 'arm64') => 'rtk-aarch64-apple-darwin.tar.gz',
    ('darwin', 'x64') => 'rtk-x86_64-apple-darwin.tar.gz',
    ('linux', 'arm64') =>
      'rtk-aarch64-unknown-linux-${libc == 'musl' ? 'musl' : 'gnu'}.tar.gz',
    // Upstream's only x64 Linux build: static, so it runs on glibc too.
    ('linux', 'x64') => 'rtk-x86_64-unknown-linux-musl.tar.gz',
    ('win', 'x64') => 'rtk-x86_64-pc-windows-msvc.zip',
    _ => null,
  };
}
