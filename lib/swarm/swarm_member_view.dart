import 'package:flutter/material.dart';

import '../chat/widgets/pixel_loader.dart';
import '../icons/brand_logos.dart';
import '../kernel/agent_kernel.dart';
import '../l10n/l10n.dart';
import '../models/model_brand.dart';
import '../models/model_provider.dart' show effortLabel;
import '../theme/app_theme.dart';
import '../theme/codicons.dart';
import '../workspace/workspace.dart';
import 'swarm_board.dart';
import 'swarm_runtime.dart';

/// A member as the panel shows it: the same on its card in the graph and on
/// its row in the overview.
class SwarmMemberView {
  factory SwarmMemberView(
    AppLocalizations l10n,
    SwarmRuntime runtime,
    Swarm swarm,
    SwarmBoardMember member,
  ) {
    final thread = runtime.threadOf(swarm, member.name);
    final waits = !member.killed && thread?.status == ThreadStatus.needsInput;
    final works =
        !member.killed &&
        thread != null &&
        !member.held &&
        !waits &&
        !member.asleep;
    final own = swarm.board.posts.where((post) => post.agent == member.name);
    final (doing, color, mark) = switch (member) {
      SwarmBoardMember(killed: true) => (
        l10n.swarmEnded,
        AppColors.textFaint,
        null,
      ),
      _ when thread == null => (
        l10n.swarmGone,
        AppColors.removed,
        Codicons.circleSlash,
      ),
      SwarmBoardMember(held: true) => (
        l10n.swarmPaused,
        AppColors.caution,
        Codicons.debugPause,
      ),
      _ when waits => (
        l10n.swarmWaitsOnYou,
        AppColors.caution,
        Codicons.warning,
      ),
      _ when works => (l10n.swarmWorks, AppColors.accent, null),
      SwarmBoardMember(failedOn: SwarmTurnEnd.outOfQuota) => (
        l10n.swarmOutOfQuota,
        AppColors.caution,
        Codicons.warning,
      ),
      SwarmBoardMember(failedOn: _?) => (
        l10n.swarmFailed,
        AppColors.removed,
        Codicons.error,
      ),
      SwarmBoardMember(cutOff: true) => (
        l10n.swarmCutOff,
        AppColors.textMuted,
        Codicons.debugStop,
      ),
      _ when own.lastOrNull?.isDone ?? false => (
        l10n.swarmDone,
        AppColors.added,
        Codicons.check,
      ),
      _ => (l10n.swarmAsleep, AppColors.textFaint, null),
    };
    return SwarmMemberView._(
      member,
      thread,
      name: member.isCoordinator ? l10n.swarmLead : member.name,
      posts: own.length,
      doing: doing,
      color: color,
      mark: mark,
      works: works,
      waits: waits,
    );
  }

  const SwarmMemberView._(
    this.member,
    this.thread, {
    required this.name,
    required this.posts,
    required this.doing,
    required this.color,
    required this._mark,
    required this.works,
    required this.waits,
  });

  final SwarmBoardMember member;

  /// Its conversation; null once it is gone.
  final AgentThread? thread;

  /// What it goes by: the coordinator, the lead.
  final String name;

  /// How many posts of the board are its own.
  final int posts;

  /// What it is at, in words, and their color.
  final String doing;
  final Color color;
  final IconData? _mark;

  /// In a turn; or in the middle of one, waiting on the user.
  final bool works, waits;

  /// What it is at as a small mark, pixels at play while it [works]; null
  /// where there is nothing to tell of.
  Widget? mark(double size) => works
      ? PixelLoader.subagent(size: size, color: color)
      : _mark == null
      ? null
      : Icon(_mark, size: size, color: color);

  /// Its model and effort, as its conversation has them; without who serves
  /// the model, there to tell those of one name apart.
  String get model {
    final session = thread?.isOpen ?? false ? thread!.session : null;
    return [
      ?(session?.models?.selected.label ?? member.model)?.split(' · ').first,
      if (session?.selected(KernelChoiceKind.effort) case final effort?)
        effortLabel(effort),
    ].join(' · ');
  }

  /// Its model's icon, as the model menu has it; for a conversation not open,
  /// its maker's logo.
  Widget icon(double size) {
    final option = thread?.isOpen ?? false
        ? thread!.session.models?.selected
        : null;
    final color = AppColors.textPrimary;
    return option?.iconBuilder?.call(size, color) ??
        switch (ModelBrand.ofModel(option?.label ?? member.model ?? '')) {
          final brand? => BrandLogo(brand, size: size, color: color),
          null => Icon(
            option?.icon ?? Codicons.sparkle,
            size: size,
            color: color,
          ),
        };
  }
}
