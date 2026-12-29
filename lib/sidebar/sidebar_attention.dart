import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../chat/widgets/hover_builder.dart';
import '../ide/ide_hover.dart';
import '../kernel/kernel_types.dart';
import '../l10n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/svg_icons.dart';
import '../theme/theme_optical_widgets.dart';
import '../theme/workbench_theme.dart' show themeColors;
import '../workspace/workspace.dart';
import 'sidebar.dart' show StatusIndicator;

/// How long an idle thread completed in this run gets the live-completion boost.
const sidebarAttentionRecentWindow = Duration(hours: 2);

/// Window for idle unpinned threads to appear based on their last update time.
const sidebarAttentionColdStartWindow = Duration(hours: 24);

/// Maximum number of unpinned, recently completed entries.
const sidebarAttentionMaxRecent = 8;

/// Recency half-life used by the attention ranking formula.
const _recencyHalfLifeMinutes = 30.0;

/// Maximum recency points added to a conversation's rank score.
const _maxRecencyScore = 120.0;

/// Base scores by conversation state.
///
/// The gaps guarantee that any conversation blocked on user input always ranks
/// above non-blocking states, while allowing pinned running/completed threads
/// to rise naturally above older unpinned threads.
const _baseNeedsInput = 1200.0;
const _baseUnread = 700.0;
const _baseRunning = 550.0;
const _baseRunCompleted = 260.0;
const _baseRecentIdle = 120.0;
const _basePinnedIdle = 40.0;

/// Additive focus boosts.
const _boostPinnedThread = 220.0;
const _boostPinnedProject = 40.0;
const _boostPendingDiff = 30.0;

/// Which category an entry falls into among those the bell ranks.
enum AttentionBucket {
  /// Waiting on the user: approval, question, or a plan to start.
  needsInput,

  /// Finished unseen since the user last looked.
  unread,

  /// Actively streaming or running background tasks.
  running,

  /// Pinned by the user and currently idle.
  pinned,

  /// Recently completed or active and currently idle.
  recentCompleted,
}

/// Specific reason shown on the row's subtitle badge.
enum AttentionReason { approval, question, plan, unread, running, completed }

@immutable
class AttentionEntry {
  const AttentionEntry({
    required this.thread,
    required this.bucket,
    required this.reason,
    required this.at,
    required this.score,
    required this.pinned,
  });

  final AgentThread thread;
  final AttentionBucket bucket;
  final AttentionReason reason;
  final DateTime at;
  final double score;
  final bool pinned;

  bool get isActive =>
      bucket == AttentionBucket.needsInput ||
      bucket == AttentionBucket.unread ||
      bucket == AttentionBucket.running;
}

/// The snapshot behind the bell button's badge and the sidebar's inbox.
@immutable
class SidebarAttentionSnapshot {
  const SidebarAttentionSnapshot({required this.entries});

  /// All selected conversations in descending rank order.
  final List<AttentionEntry> entries;

  bool get isEmpty => entries.isEmpty;

  bool get hasUnread =>
      entries.any((entry) => entry.bucket == AttentionBucket.unread);

  /// The badge dot on the bell button: amber when any conversation waits on
  /// the user, accent when any is unread, null otherwise. Intentionally
  /// includes conversations currently visible on screen.
  ThreadStatus? get badge =>
      entries.any((entry) => entry.bucket == AttentionBucket.needsInput)
      ? ThreadStatus.needsInput
      : hasUnread
      ? ThreadStatus.unread
      : null;
}

double _recencyScore(DateTime at, DateTime clock) {
  final ageMinutes = math.max(0.0, clock.difference(at).inSeconds / 60.0);
  return _maxRecencyScore / (1.0 + ageMinutes / _recencyHalfLifeMinutes);
}

int _compareEntries(AttentionEntry a, AttentionEntry b) {
  final byScore = b.score.compareTo(a.score);
  if (byScore != 0) return byScore;
  return b.at.compareTo(a.at);
}

/// Collects and ranks conversations for the bell (its badge, the sidebar's
/// inbox) across
/// all hosts (local + SSH).
///
/// Ranking combines three signals:
/// - **State base weight**: `needsInput` (1200) > `unread` (700) >
///   `running` (550) > live-completed within 2h (260) > recent idle within
///   24h (120) > older pinned idle (40).
/// - **Focus boosts**: pinned thread (+220), pinned project (+40), pending
///   code diff (+30).
/// - **Smooth recency decay**: `120 / (1 + ageMinutes / 30)` (30-minute
///   half-life).
///
/// Active items and pins are always kept. Other idle candidates
/// are capped at [sidebarAttentionMaxRecent],
/// and the combined list is ordered by descending score.
SidebarAttentionSnapshot collectSidebarAttention(
  Workspace workspace, {
  DateTime? now,
}) {
  final clock = now ?? DateTime.now();
  final active = <AttentionEntry>[];
  final passive = <AttentionEntry>[];

  for (final thread in workspace.threads) {
    if (thread.archived ||
        workspace.isHidden(thread.project) ||
        !workspace.listsInSidebar(thread) ||
        !workspace.matchesSidebarTagFilter(thread) ||
        thread.untouched) {
      continue;
    }

    final pinned = thread.pinned;
    final boosts =
        (pinned ? _boostPinnedThread : 0.0) +
        (workspace.isPinnedProject(thread.project)
            ? _boostPinnedProject
            : 0.0) +
        (thread.diff != null ? _boostPendingDiff : 0.0);

    switch (thread.shownStatus) {
      case ThreadStatus.needsInput:
        final at = thread.needsInputSince ?? thread.updatedAt;
        active.add(
          AttentionEntry(
            thread: thread,
            bucket: AttentionBucket.needsInput,
            reason: _needsInputReason(thread),
            at: at,
            score: _baseNeedsInput + boosts + _recencyScore(at, clock),
            pinned: pinned,
          ),
        );
      case ThreadStatus.unread:
        final at = thread.lastCompletedAt ?? thread.updatedAt;
        active.add(
          AttentionEntry(
            thread: thread,
            bucket: AttentionBucket.unread,
            reason: AttentionReason.unread,
            at: at,
            score: _baseUnread + boosts + _recencyScore(at, clock),
            pinned: pinned,
          ),
        );
      case ThreadStatus.running:
        final at = thread.runningSince ?? thread.updatedAt;
        active.add(
          AttentionEntry(
            thread: thread,
            bucket: AttentionBucket.running,
            reason: AttentionReason.running,
            at: at,
            score: _baseRunning + boosts + _recencyScore(at, clock),
            pinned: pinned,
          ),
        );
      case ThreadStatus.idle:
        final completedAt = thread.lastCompletedAt;
        final isLiveCompleted =
            completedAt != null &&
            clock.difference(completedAt) <= sidebarAttentionRecentWindow;
        final isRecent =
            clock.difference(thread.updatedAt) <=
            sidebarAttentionColdStartWindow;
        if (!isLiveCompleted && !isRecent && !pinned) continue;

        final at = isLiveCompleted ? completedAt : thread.updatedAt;
        final base = isLiveCompleted
            ? _baseRunCompleted
            : isRecent
            ? _baseRecentIdle
            : _basePinnedIdle;
        (pinned ? active : passive).add(
          AttentionEntry(
            thread: thread,
            bucket: pinned
                ? AttentionBucket.pinned
                : AttentionBucket.recentCompleted,
            reason: AttentionReason.completed,
            at: at,
            score: base + boosts + _recencyScore(at, clock),
            pinned: pinned,
          ),
        );
    }
  }

  passive.sort(_compareEntries);
  final combined = [...active, ...passive.take(sidebarAttentionMaxRecent)]
    ..sort(_compareEntries);

  return SidebarAttentionSnapshot(entries: combined);
}

AttentionReason _needsInputReason(AgentThread thread) {
  final interaction = thread.pendingInteraction;
  if (interaction is ApprovalRequest) return AttentionReason.approval;
  if (interaction is QuestionRequest) return AttentionReason.question;
  if (thread.canStartPlan) return AttentionReason.plan;
  return AttentionReason.question;
}

/// Widget key for the bell trigger button, useful for testing.
const sidebarAttentionButtonKey = Key('sidebar-attention-button');

/// Bell button in the sidebar heading with a status dot badge: shows the
/// sidebar's inbox, what [collectSidebarAttention] ranks first, lit while
/// it does.
class SidebarAttentionButton extends StatelessWidget {
  const SidebarAttentionButton({
    super.key,
    required this.workspace,
    required this.onTap,
    this.selected = false,
    this.surface,
    this.now,
  });

  final Workspace workspace;
  final VoidCallback onTap;
  final bool selected;

  /// Background color behind the button, used to outline the badge dot.
  final Color? surface;

  /// Optional clock override for deterministic tests.
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final clock = now?.call() ?? DateTime.now();
    final badge = collectSidebarAttention(workspace, now: clock).badge;
    final dotBorder = surface ?? AppColors.sidebarSurface;
    // Lit, a tinted round, as the inbox it shows is on.
    final radius = BorderRadius.circular(selected ? 10 : 5);

    return Padding(
      padding: const EdgeInsets.only(right: 2),
      child: IdeHover(
        message: l10n.sidebarAttentionTitle,
        excludeFromSemantics: true,
        child: Semantics(
          button: true,
          selected: selected,
          label: l10n.sidebarAttentionTitle,
          child: HoverBuilder(
            cursor: SystemMouseCursors.click,
            builder: (context, hovered) => GestureDetector(
              key: sidebarAttentionButtonKey,
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: OpticalControlSurface(
                tier: OpticalControlTier.ghost,
                hovered: hovered,
                selected: selected,
                width: 20,
                height: 20,
                borderRadius: radius,
                fallbackDecoration: BoxDecoration(
                  color: selected
                      ? AppColors.accent.withValues(alpha: 0.16)
                      : hovered
                      ? themeColors['toolbar.hoverBackground']
                      : Colors.transparent,
                  borderRadius: radius,
                ),
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    AppIcon(
                      SvgIcons.bell,
                      size: 13,
                      color: selected
                          ? AppColors.accent
                          : hovered
                          ? AppColors.text
                          : AppColors.textMuted,
                    ),
                    if (badge != null)
                      Positioned(
                        right: 1,
                        top: 1,
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: badge == ThreadStatus.needsInput
                                ? StatusIndicator.needsInputColor
                                : AppColors.accent,
                            border: Border.all(color: dotBorder, width: 1),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
