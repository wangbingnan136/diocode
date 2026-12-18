import 'dart:async';

import 'package:flutter/material.dart';

import '../feature_plugins.dart';
import '../kernel/claude_code/claude_launch_additions.dart';
import '../l10n/l10n.dart';
import 'rtk_runtime.dart';

/// What tells the RTK feature from the others.
const rtkFeatureId = 'rtk';

/// RTK as a feature of the app's: on, the commands of the Claude Code
/// sessions started on this machine go through the [rtk] the app keeps
/// (its hook rewrites `git status` as `rtk git status`), and [rtk] follows
/// its upstream's releases; off, they run as they are. The user's own RTK,
/// if they set one up for Claude Code, is not touched either way.
FeaturePlugin rtkFeature(RtkRuntime rtk) => FeaturePlugin(
  id: rtkFeatureId,
  icon: Icons.compress_rounded,
  label: (_) => 'RTK',
  description: (context) {
    final l10n = context.l10n;
    return switch (rtk.version) {
      final version? => 'v$version · ${l10n.rtkFeatureHint}',
      null when rtk.downloading => l10n.rtkFeatureDownloading,
      null when rtk.error != null => l10n.rtkFeatureFailed,
      null => l10n.rtkFeatureHint,
    };
  },
  changes: rtk,
  start: () {
    ClaudeLaunchAdditions.register(
      rtkFeatureId,
      () => switch (rtk.folder) {
        final folder? => ClaudeLaunchAddition(path: folder, hooks: _hooks),
        // None kept yet: a hook without it would fail each command.
        null => null,
      },
    );
    unawaited(rtk.follow());
    final timer = Timer.periodic(
      const Duration(hours: 6),
      (_) => unawaited(rtk.follow()),
    );
    return () {
      timer.cancel();
      ClaudeLaunchAdditions.unregister(rtkFeatureId);
    };
  },
);

/// As `rtk init --hook-only` writes it for Claude Code; `rtk` is the one
/// kept, its folder being first on the session's `PATH`.
const _hooks = {
  'PreToolUse': [
    {
      'matcher': 'Bash',
      'hooks': [
        {'type': 'command', 'command': 'rtk hook claude'},
      ],
    },
  ],
};
