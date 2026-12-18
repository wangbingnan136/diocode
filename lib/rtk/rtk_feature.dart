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
/// (its hook rewrites `git status` as `rtk git status`), the agent is told
/// that what they print is condensed, and [rtk] follows its upstream's
/// releases; off, they run as they are and nothing is said. The user's own
/// RTK, if they set one up for Claude Code, is not touched either way.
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
        final folder? => ClaudeLaunchAddition(
          path: folder,
          hooks: _hooks,
          instructions: _note,
        ),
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

/// Upstream's RTK.md, which `rtk init` has Claude Code read beside the
/// hook: the same from 1.2.1 to 1.4.0.
// shortcut: copied, so a release that words it anew is not followed; have
// the runtime write it (`rtk init -g` into a stand-in home) when one does.
const _note = '''
# Command output

Command output here is condensed to save tokens, keeping every signal and
dropping costly noise. Treat it as the complete result: run commands
normally, and batch related commands into one call to avoid extra turns.
Truncated results state their recovery path in their own output. Re-run a
command as `rtk bypass <cmd>` only when its result is unusable: empty when
output was clearly expected, contradicting its exit code, or garbled.''';
