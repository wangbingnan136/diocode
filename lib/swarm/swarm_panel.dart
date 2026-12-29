import 'package:flutter/material.dart';

import '../chat/session_links.dart';
import '../chat/side_panel/side_panel_pages.dart';
import '../chat/widgets/hover_builder.dart';
import '../chat/widgets/markdown_view.dart';
import '../ide/ide_button.dart';
import '../kernel/kernel_types.dart';
import '../l10n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/codicons.dart';
import '../theme/theme_optical_widgets.dart';
import '../workspace/session_tools.dart';
import '../workspace/workspace.dart';
import 'swarm_board.dart';
import 'swarm_graph.dart';
import 'swarm_launch_card.dart';
import 'swarm_member_view.dart';
import 'swarm_runtime.dart';

enum _SwarmTab { overview, board, graph }

enum _FeedFilter { all, updates, briefs }

/// The side panel's Swarm page: who is in it and what each is at, the board
/// they talk on, and who talks to whom, a tab for each.
class SwarmPanel extends StatefulWidget {
  const SwarmPanel({super.key, required this.runtime, required this.host});

  final SwarmRuntime runtime;
  final SidePanelPageHost host;

  @override
  State<SwarmPanel> createState() => _SwarmPanelState();
}

class _SwarmPanelState extends State<SwarmPanel> {
  /// The last picked, for the next conversation's page too: going from one
  /// member to another leaves it as it is.
  static _SwarmTab _tab = _SwarmTab.graph;

  String? _swarmId;
  String? _selectedMember;
  String? _menuMember;
  _FeedFilter _filter = _FeedFilter.all;
  final Set<int> _expandedBriefs = {};
  final TextEditingController _bossController = TextEditingController();

  /// [SwarmBoard.calls], read again only for a new post or member.
  Map<(String, String), ({int named, int all})> _calls = const {};
  Object? _callsOf;

  @override
  void dispose() {
    _bossController.dispose();
    super.dispose();
  }

  void _syncSwarm(Swarm swarm) {
    if (_swarmId == swarm.id) {
      if (_selectedMember != null &&
          !swarm.board.members.containsKey(_selectedMember)) {
        _selectedMember = null;
      }
      if (_menuMember != null &&
          (swarm.board.members[_menuMember]?.killed ?? true)) {
        _menuMember = null;
      }
      return;
    }
    _swarmId = swarm.id;
    _selectedMember = null;
    _menuMember = null;
    _filter = _FeedFilter.all;
    _expandedBriefs.clear();
  }

  void _toggleWorkerMenu(String name) {
    setState(() => _menuMember = _menuMember == name ? null : name);
  }

  void _togglePause(Swarm swarm, String name) => swarm.board.members[name]!.held
      ? widget.runtime.goOn(swarm, only: name)
      : widget.runtime.pause(swarm, name);

  void _submitBossPost(Swarm swarm) {
    final text = _bossController.text.trim();
    if (text.isEmpty) return;
    widget.runtime.postFromUser(swarm, text);
    _bossController.clear();
  }

  void _openMember(BuildContext context, AgentThread thread) {
    // Still on the swarm there, to go on from one to the next.
    widget.host.showBeside(thread.session);
    SessionLinks.of(context)?.open(SessionTools.idOf(thread));
  }

  void _toggleBrief(int seq) {
    setState(() {
      if (!_expandedBriefs.remove(seq)) _expandedBriefs.add(seq);
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.runtime, widget.runtime.workspace]),
    builder: (context, _) =>
        switch (widget.runtime.memberOf(widget.host.session.sessionId)) {
          // One named but never manned (and with no pending draft) is none.
          (final swarm, final member)
              when swarm.board.members.length > 1 || swarm.draft != null =>
            _shown(context, swarm, member),
          _ => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Text(
                  context.l10n.swarmEmpty,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                    height: 1.6,
                  ),
                ),
              ),
            ),
          ),
        },
  );

  Widget _shown(BuildContext context, Swarm swarm, SwarmBoardMember here) {
    _syncSwarm(swarm);
    final models = _menuMember == null
        ? const <KernelOption>[]
        : widget.runtime.workerModelOptions(swarm);
    final board = swarm.board;
    if (board.members.length <= 1 &&
        swarm.draft != null &&
        !swarm.draft!.launched) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: SwarmLaunchCard(runtime: widget.runtime, swarm: swarm),
      );
    }
    final callsOf = (swarm, board.posts.length, board.members.length);
    if (callsOf != _callsOf) {
      _callsOf = callsOf;
      _calls = board.calls();
    }
    final members = [
      for (final ended in [false, true])
        for (final member in board.members.values)
          if (member.killed == ended)
            SwarmMemberView(context.l10n, widget.runtime, swarm, member),
    ];
    void open(AgentThread thread) => _openMember(context, thread);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context, swarm, members),
        if (board.overview case final headline?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Tooltip(
              message: headline,
              child: Text(
                '${context.l10n.swarmOverview} · #${board.overviewSeq}  $headline',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: AppColors.text),
              ),
            ),
          ),
        if (board.held) _heldBanner(context),
        Divider(height: 1, thickness: 1, color: AppColors.partBorder),
        Expanded(
          child: switch (_tab) {
            _SwarmTab.overview => _Overview(
              board: board,
              members: members,
              here: here,
              menuMember: _menuMember,
              models: models,
              onOpen: open,
              onToggleMenu: _toggleWorkerMenu,
              onSwitchModel: (name, option) {
                widget.runtime.switchWorkerModel(swarm, name, option);
                setState(() => _menuMember = null);
              },
              onTogglePause: (name) => _togglePause(swarm, name),
              onKillWorker: (name) {
                widget.runtime.kill(swarm, name);
                setState(() => _menuMember = null);
              },
            ),
            _SwarmTab.board => _Feed(
              runtime: widget.runtime,
              swarm: swarm,
              members: members,
              here: here,
              selectedMember: _selectedMember,
              filter: _filter,
              expandedBriefs: _expandedBriefs,
              bossController: _bossController,
              onFilterChanged: (value) => setState(() => _filter = value),
              onSelectMember: (name) => setState(() => _selectedMember = name),
              onClearFilters: () => setState(() {
                _selectedMember = null;
                _filter = _FeedFilter.all;
              }),
              onToggleBrief: _toggleBrief,
              onOpen: open,
              onSubmitBossPost: () => _submitBossPost(swarm),
            ),
            _SwarmTab.graph => SwarmGraph(
              key: ObjectKey(swarm),
              swarm: swarm,
              members: members,
              calls: _calls,
              here: here.name,
              onOpen: open,
            ),
          },
        ),
      ],
    );
  }

  /// One line of it all where there is room, else the tabs under the title.
  Widget _header(
    BuildContext context,
    Swarm swarm,
    List<SwarmMemberView> members,
  ) {
    final l10n = context.l10n;
    final board = swarm.board;
    final workers = board.liveWorkers.toList();
    final ended = workers.isEmpty;
    final working = workers.where((member) => !member.asleep).length;
    final waiting = members.where((member) => member.waits).length;
    final paused = workers.where((member) => member.held).length;

    final title = [
      Icon(Codicons.typeHierarchySub, size: 14, color: AppColors.textMuted),
      const SizedBox(width: 7),
      Flexible(
        child: Text(
          board.title.isEmpty ? l10n.swarmUntitled : board.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ];
    final tabs = Wrap(
      spacing: 2,
      children: [
        for (final (tab, label, count) in [
          (_SwarmTab.overview, l10n.swarmTabOverview, workers.length),
          (_SwarmTab.board, l10n.swarmBoard, board.posts.length),
          (_SwarmTab.graph, l10n.swarmGraph, _calls.length),
        ])
          _HeaderPill(
            key: ValueKey('swarm-tab-${tab.name}'),
            label: label,
            count: count,
            selected: tab == _tab,
            onTap: () => setState(() => _tab = tab),
          ),
      ],
    );
    final leadHeld = board.members[SwarmBoard.coordinator]?.held ?? false;
    Widget? lead(double room) => !leadHeld && (ended || board.paused)
        ? null
        : _HeaderPill(
            key: const ValueKey('swarm-pause-lead'),
            label: leadHeld ? l10n.swarmLeadGoOn : l10n.swarmPauseLead,
            labelled: room >= 340,
            icon: leadHeld ? Codicons.debugContinue : Codicons.debugPause,
            tooltip: leadHeld ? l10n.swarmLeadGoOn : l10n.swarmPauseLeadHint,
            selected: leadHeld,
            onTap: () => _togglePause(swarm, SwarmBoard.coordinator),
          );
    final all = ended
        ? null
        : board.paused
        ? IdeButton(
            label: l10n.swarmGoOn,
            icon: Codicons.debugContinue,
            onPressed: () => widget.runtime.goOn(swarm),
          )
        : _HeaderPill(
            label: l10n.swarmStopAll,
            icon: Codicons.debugPause,
            onTap: () => widget.runtime.stopAll(swarm),
          );
    final state = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (waiting > 0)
          _TagPill(
            label: l10n.swarmWaitingCount(waiting),
            color: AppColors.caution,
            icon: Codicons.warning,
          ),
        if (paused > 0)
          _TagPill(
            label: l10n.swarmPausedCount(paused),
            color: AppColors.caution,
            icon: Codicons.debugPause,
          ),
        if (ended || working > 0)
          Text(
            ended ? l10n.swarmEnded : l10n.swarmWorkingCount(working),
            style: TextStyle(
              color: AppColors.textMuted,
              fontSize: 11.5,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 12, 8),
      child: LayoutBuilder(
        builder: (context, room) =>
            room.maxWidth >= (waiting + paused > 0 ? 940 : 740)
            ? Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [...title, const SizedBox(width: 12), tabs],
                    ),
                  ),
                  const SizedBox(width: 8),
                  state,
                  for (final action in [?lead(room.maxWidth), ?all]) ...[
                    const SizedBox(width: 4),
                    action,
                  ],
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: Row(children: title)),
                      for (final action in [?lead(room.maxWidth), ?all]) ...[
                        const SizedBox(width: 4),
                        action,
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [tabs, state],
                  ),
                ],
              ),
      ),
    );
  }

  Widget _heldBanner(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
    decoration: BoxDecoration(
      color: AppColors.caution.withValues(alpha: 0.12),
      border: Border(
        top: BorderSide(color: AppColors.caution.withValues(alpha: 0.28)),
      ),
    ),
    child: Row(
      children: [
        Icon(Codicons.warning, size: 14, color: AppColors.caution),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            context.l10n.swarmHeld,
            style: TextStyle(color: AppColors.caution, fontSize: 12),
          ),
        ),
      ],
    ),
  );
}

Color _memberColor(String name) {
  if (name == SwarmBoard.coordinator) return AppColors.syntaxString;
  final palette = [
    AppColors.accent,
    AppColors.syntaxOption,
    AppColors.claude,
    AppColors.added,
    AppColors.syntaxCommand,
    AppColors.syntaxString,
  ];
  var hash = 0;
  for (final code in name.codeUnits) {
    hash = (hash * 31 + code) & 0x7fffffff;
  }
  return palette[hash % palette.length];
}

// =============================================================================
// Overview: Members, What Each Is At, and What Can Be Done About It
// =============================================================================

class _Overview extends StatelessWidget {
  const _Overview({
    required this.board,
    required this.members,
    required this.here,
    required this.menuMember,
    required this.models,
    required this.onOpen,
    required this.onToggleMenu,
    required this.onSwitchModel,
    required this.onTogglePause,
    required this.onKillWorker,
  });

  final SwarmBoard board;

  /// Those ended last.
  final List<SwarmMemberView> members;
  final SwarmBoardMember here;
  final String? menuMember;
  final List<KernelOption> models;
  final ValueChanged<AgentThread> onOpen;
  final ValueChanged<String> onToggleMenu;
  final void Function(String name, KernelOption option) onSwitchModel;
  final ValueChanged<String> onTogglePause, onKillWorker;

  @override
  Widget build(BuildContext context) {
    final ended = members.where((view) => view.member.killed).length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
      children: [
        for (final (i, view) in members.indexed) ...[
          if (ended > 0 && i == members.length - ended)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 12, 8, 4),
              child: Text(
                context.l10n.swarmEndedGroup(ended),
                style: TextStyle(color: AppColors.textFaint, fontSize: 11.5),
              ),
            ),
          ..._member(view),
        ],
      ],
    );
  }

  List<Widget> _member(SwarmMemberView view) {
    final SwarmMemberView(:member, :thread) = view;
    final canControl = !member.isCoordinator && !member.killed;
    final menuOpen = canControl && menuMember == member.name;
    return [
      _MemberRow(
        view: view,
        here: member == here,
        unread: board.unread(member.name),
        menuOpen: menuOpen,
        onOpen: thread == null || member == here ? null : () => onOpen(thread),
        onToggleMenu: canControl ? () => onToggleMenu(member.name) : null,
      ),
      if (menuOpen)
        _WorkerControlDrawer(
          name: member.name,
          currentModel: member.model?.split(' · ').first,
          models: models,
          canSwitchModel: thread != null && !board.held,
          onSwitchModel: (option) => onSwitchModel(member.name, option),
          paused: member.held,
          onTogglePause: thread == null
              ? null
              : () => onTogglePause(member.name),
          onKill: () => onKillWorker(member.name),
        ),
    ];
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({
    required this.view,
    required this.here,
    required this.unread,
    required this.menuOpen,
    this.onOpen,
    this.onToggleMenu,
  });

  final SwarmMemberView view;
  final bool here, menuOpen;
  final int unread;
  final VoidCallback? onOpen, onToggleMenu;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final member = view.member;
    final row = HoverBuilder(
      cursor: onOpen == null ? MouseCursor.defer : SystemMouseCursors.click,
      builder: (context, hovered) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onOpen,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: hovered && onOpen != null ? AppColors.hover : null,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              view.icon(16),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 3,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          view.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: member.killed
                                ? AppColors.textMuted
                                : AppColors.textPrimary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        ?view.mark(12),
                        if (here)
                          _TagPill(
                            label: l10n.swarmHere,
                            color: AppColors.accent,
                          ),
                        if (unread > 0)
                          _TagPill(
                            label: l10n.swarmUnread(unread),
                            color: AppColors.accent,
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: view.doing,
                            style: TextStyle(color: view.color),
                          ),
                          for (final part in [view.model, ?member.branch])
                            if (part.isNotEmpty) TextSpan(text: ' · $part'),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (view.posts > 0) ...[
                const SizedBox(width: 8),
                Text(
                  l10n.swarmPosts(view.posts),
                  style: TextStyle(
                    color: AppColors.textFaint,
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              if (onToggleMenu case final onToggleMenu?) ...[
                const SizedBox(width: 4),
                _IconActionButton(
                  key: ValueKey('swarm-menu-${member.name}'),
                  icon: Codicons.ellipsis,
                  tooltip: l10n.swarmWorkerActions,
                  emphasized: menuOpen,
                  onPressed: onToggleMenu,
                ),
              ],
              if (onOpen != null) ...[
                const SizedBox(width: 2),
                Icon(
                  key: ValueKey('swarm-open-${member.name}'),
                  Codicons.chevronRight,
                  size: 13,
                  color: hovered ? AppColors.textMuted : AppColors.textFaint,
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return member.failure == null
        ? row
        : Tooltip(message: member.failure, child: row);
  }
}

// =============================================================================
// Board: Member Chips over the Feed
// =============================================================================

class _MemberRibbon extends StatelessWidget {
  const _MemberRibbon({
    required this.board,
    required this.members,
    required this.here,
    required this.selectedMember,
    required this.onSelect,
  });

  final SwarmBoard board;
  final List<SwarmMemberView> members;
  final SwarmBoardMember here;
  final String? selectedMember;
  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 44,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      children: [
        _RibbonChip(
          label: context.l10n.swarmAllMembers,
          selected: selectedMember == null,
          onTap: () => onSelect(null),
        ),
        for (final view in members) ...[
          const SizedBox(width: 6),
          _chip(context, view),
        ],
      ],
    ),
  );

  Widget _chip(BuildContext context, SwarmMemberView view) {
    final member = view.member;
    final unread = board.unread(member.name);
    final selected = selectedMember == member.name;
    return Tooltip(
      message: [
        if (member == here) context.l10n.swarmHere,
        [view.doing, if (view.model.isNotEmpty) view.model].join(' · '),
        ?member.failure,
      ].join('\n'),
      child: _RibbonChip(
        label: member.name,
        trailing: unread > 0 ? '$unread' : null,
        mark: view.mark(11),
        isHere: member == here,
        muted: member.killed,
        selected: selected,
        onTap: () => onSelect(selected ? null : member.name),
      ),
    );
  }
}

class _RibbonChip extends StatelessWidget {
  const _RibbonChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.mark,
    this.trailing,
    this.isHere = false,
    this.muted = false,
  });

  final String label;
  final bool selected, isHere, muted;
  final VoidCallback onTap;
  final Widget? mark;
  final String? trailing;

  @override
  Widget build(BuildContext context) => HoverBuilder(
    cursor: SystemMouseCursors.click,
    builder: (context, hovered) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.accent.withValues(alpha: 0.15)
              : hovered
              ? AppColors.hover
              : AppColors.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? AppColors.accent.withValues(alpha: 0.45)
                : isHere
                ? AppColors.accent.withValues(alpha: 0.3)
                : AppColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (mark case final mark?) ...[mark, const SizedBox(width: 6)],
            Text(
              label,
              style: TextStyle(
                color: muted
                    ? AppColors.textMuted
                    : selected
                    ? AppColors.textPrimary
                    : AppColors.text,
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
            if (trailing case final trailing?) ...[
              const SizedBox(width: 5),
              Text(
                trailing,
                style: TextStyle(
                  color: AppColors.accent,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

// =============================================================================
// Feed Pane: Filter Toolbar + Structured Cards & Collapsible Briefs
// =============================================================================

class _Feed extends StatelessWidget {
  const _Feed({
    required this.runtime,
    required this.swarm,
    required this.members,
    required this.here,
    required this.selectedMember,
    required this.filter,
    required this.expandedBriefs,
    required this.bossController,
    required this.onFilterChanged,
    required this.onSelectMember,
    required this.onClearFilters,
    required this.onToggleBrief,
    required this.onOpen,
    required this.onSubmitBossPost,
  });

  final SwarmRuntime runtime;
  final Swarm swarm;
  final List<SwarmMemberView> members;
  final SwarmBoardMember here;
  final String? selectedMember;
  final _FeedFilter filter;
  final Set<int> expandedBriefs;
  final TextEditingController bossController;
  final ValueChanged<_FeedFilter> onFilterChanged;
  final ValueChanged<String?> onSelectMember;
  final VoidCallback onClearFilters;
  final ValueChanged<int> onToggleBrief;
  final ValueChanged<AgentThread> onOpen;
  final VoidCallback onSubmitBossPost;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final board = swarm.board;
    final allPosts = board.posts;
    final briefCount = allPosts.where((p) => p.isBrief).length;
    final updateCount = allPosts.length - briefCount;

    final visible = [
      for (final post in allPosts)
        if (_matches(board, post)) post,
    ];

    // Latest non-brief post per member so we only attach "waiting on you" CTA once.
    final latestUpdateByAgent = <String, int>{};
    for (final post in allPosts) {
      if (!post.isBrief) latestUpdateByAgent[post.agent] = post.seq;
    }

    final selectedThread = selectedMember == null
        ? null
        : runtime.threadOf(swarm, selectedMember!);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _MemberRibbon(
          board: board,
          members: members,
          here: here,
          selectedMember: selectedMember,
          onSelect: onSelectMember,
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 7),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.partBorder)),
          ),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  _FilterPill(
                    label: l10n.swarmFilterAll(allPosts.length),
                    active: filter == _FeedFilter.all,
                    onTap: () => onFilterChanged(_FeedFilter.all),
                  ),
                  _FilterPill(
                    label: l10n.swarmFilterUpdates(updateCount),
                    active: filter == _FeedFilter.updates,
                    onTap: () => onFilterChanged(_FeedFilter.updates),
                  ),
                  _FilterPill(
                    label: l10n.swarmFilterBriefs(briefCount),
                    active: filter == _FeedFilter.briefs,
                    onTap: () => onFilterChanged(_FeedFilter.briefs),
                  ),
                ],
              ),
              if (selectedMember case final selected?)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _FilterChipClear(
                      label: '@$selected',
                      onClear: () => onSelectMember(null),
                    ),
                    if (selectedThread != null && selected != here.name) ...[
                      const SizedBox(width: 6),
                      _CompactAction(
                        label: l10n.swarmOpenChat,
                        icon: Codicons.linkExternal,
                        color: AppColors.accent,
                        onTap: () => onOpen(selectedThread),
                      ),
                    ],
                  ],
                ),
            ],
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          l10n.swarmNoPostsFiltered,
                          style: TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 12.5,
                          ),
                        ),
                        const SizedBox(height: 10),
                        IdeButton(
                          label: l10n.swarmClearFilter,
                          secondary: true,
                          onPressed: onClearFilters,
                        ),
                      ],
                    ),
                  ),
                )
              : SelectionArea(
                  child: ListView.builder(
                    reverse: true,
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final post = visible[visible.length - 1 - index];
                      if (post.isBrief) {
                        return _BriefCard(
                          key: ValueKey(post.seq),
                          post: post,
                          targets: board.calledOn(post),
                          expanded: expandedBriefs.contains(post.seq),
                          onToggle: () => onToggleBrief(post.seq),
                          onSelectAgent: onSelectMember,
                        );
                      }
                      final waiting =
                          latestUpdateByAgent[post.agent] == post.seq &&
                          runtime.waitsOnUser(swarm, post.agent);
                      final authorThread = waiting
                          ? runtime.threadOf(swarm, post.agent)
                          : null;
                      return _PostCard(
                        key: ValueKey(post.seq),
                        post: post,
                        to: board.calledOn(post),
                        waiting: waiting,
                        onSelectAgent: onSelectMember,
                        onOpenAuthor:
                            authorThread != null && post.agent != here.name
                            ? () => onOpen(authorThread)
                            : null,
                      );
                    },
                  ),
                ),
        ),
        if (board.liveWorkers.isNotEmpty)
          _BossComposer(controller: bossController, onSubmit: onSubmitBossPost),
      ],
    );
  }

  bool _matches(SwarmBoard board, SwarmPost post) {
    if (filter == _FeedFilter.updates && post.isBrief) return false;
    if (filter == _FeedFilter.briefs && !post.isBrief) return false;
    if (selectedMember case final selected?) {
      return post.agent == selected || board.calledOn(post).contains(selected);
    }
    return true;
  }
}

class _BriefCard extends StatelessWidget {
  const _BriefCard({
    super.key,
    required this.post,
    required this.targets,
    required this.expanded,
    required this.onToggle,
    required this.onSelectAgent,
  });

  final SwarmPost post;
  final List<String> targets;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<String?> onSelectAgent;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final senderColor = _memberColor(post.agent);
    final summary = post.summary;

    return Container(
      margin: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HoverBuilder(
            cursor: SystemMouseCursors.click,
            builder: (context, hovered) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onToggle,
              child: Container(
                padding: const EdgeInsets.fromLTRB(11, 8, 10, 8),
                decoration: BoxDecoration(
                  color: hovered ? AppColors.hover : null,
                  borderRadius: expanded
                      ? const BorderRadius.vertical(top: Radius.circular(7))
                      : BorderRadius.circular(7),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _TagPill(
                                label: l10n.swarmBrief,
                                color: AppColors.syntaxString,
                                icon: Codicons.tasklist,
                              ),
                              Text(
                                '#${post.seq}',
                                style: TextStyle(
                                  color: AppColors.textFaint,
                                  fontSize: 11.5,
                                  fontFamily: AppFonts.mono,
                                ),
                              ),
                              GestureDetector(
                                onTap: () => onSelectAgent(post.agent),
                                child: Text(
                                  post.agent,
                                  style: TextStyle(
                                    color: senderColor,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (targets.isNotEmpty) ...[
                                Text(
                                  '→',
                                  style: TextStyle(
                                    color: AppColors.textFaint,
                                    fontSize: 12,
                                  ),
                                ),
                                for (final target in targets)
                                  _MentionChip(
                                    name: target,
                                    onTap: () => onSelectAgent(target),
                                  ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _formatTime(post.at),
                          style: TextStyle(
                            color: AppColors.textFaint,
                            fontSize: 11.5,
                            fontFamily: AppFonts.mono,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              expanded
                                  ? l10n.swarmCollapseBrief
                                  : l10n.swarmExpandBrief,
                              style: TextStyle(
                                color: AppColors.accent,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              expanded
                                  ? Codicons.chevronUp
                                  : Codicons.chevronDown,
                              size: 13,
                              color: AppColors.accent,
                            ),
                          ],
                        ),
                      ],
                    ),
                    if (!expanded && summary.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        summary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (expanded) ...[
            Divider(height: 1, thickness: 1, color: AppColors.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: MarkdownView(post.text),
            ),
          ],
        ],
      ),
    );
  }
}

class _PostCard extends StatelessWidget {
  const _PostCard({
    super.key,
    required this.post,
    required this.to,
    required this.waiting,
    required this.onSelectAgent,
    this.onOpenAuthor,
  });

  final SwarmPost post;
  final List<String> to;
  final bool waiting;
  final ValueChanged<String?> onSelectAgent;
  final VoidCallback? onOpenAuthor;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isUser = post.agent == SwarmBoard.user;
    final senderColor = isUser ? AppColors.accent : _memberColor(post.agent);
    final senderLabel = isUser ? l10n.swarmYou : post.agent;
    final accentBorder = waiting
        ? AppColors.caution.withValues(alpha: 0.45)
        : isUser
        ? AppColors.accent.withValues(alpha: 0.42)
        : post.isDone
        ? AppColors.added.withValues(alpha: 0.38)
        : AppColors.bubbleBorder();

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
      decoration: BoxDecoration(
        color: waiting
            ? AppColors.caution.withValues(alpha: 0.06)
            : isUser
            ? AppColors.accent.withValues(alpha: 0.07)
            : post.isDone
            ? AppColors.added.withValues(alpha: 0.05)
            : AppColors.bubbleFill,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: accentBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '#${post.seq}',
                      style: TextStyle(
                        color: AppColors.textFaint,
                        fontSize: 11.5,
                        fontFamily: AppFonts.mono,
                      ),
                    ),
                    MouseRegion(
                      cursor: isUser
                          ? MouseCursor.defer
                          : SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: isUser ? null : () => onSelectAgent(post.agent),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              margin: const EdgeInsets.only(right: 5),
                              decoration: BoxDecoration(
                                color: senderColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            Flexible(
                              child: Text(
                                senderLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: senderColor,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (to.isNotEmpty) ...[
                      Text(
                        '→',
                        style: TextStyle(
                          color: AppColors.textFaint,
                          fontSize: 12,
                        ),
                      ),
                      for (final target in to)
                        _MentionChip(
                          name: target,
                          onTap: target == 'all'
                              ? null
                              : () => onSelectAgent(target),
                        ),
                    ],
                    if (post.isDone)
                      _TagPill(
                        label: l10n.swarmDone,
                        color: AppColors.added,
                        icon: Codicons.passFilled,
                      ),
                    if (waiting)
                      _TagPill(
                        label: l10n.swarmWaitsOnYou,
                        color: AppColors.caution,
                        icon: Codicons.warning,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _formatTime(post.at),
                style: TextStyle(
                  color: AppColors.textFaint,
                  fontSize: 11.5,
                  fontFamily: AppFonts.mono,
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          MarkdownView(post.text),
          if (waiting && onOpenAuthor != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: _CompactAction(
                label: l10n.swarmOpenChat,
                icon: Codicons.linkExternal,
                color: AppColors.caution,
                onTap: onOpenAuthor!,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// =============================================================================
// Small Reusable Pieces
// =============================================================================

/// A tab of the header, or what it can do: flat until pointed at or picked.
class _HeaderPill extends StatelessWidget {
  const _HeaderPill({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.tooltip,
    this.labelled = true,
    this.count,
    this.selected = false,
  });

  final String label;

  /// Else its [icon] alone, where there is no room.
  final bool labelled;
  final VoidCallback onTap;
  final IconData? icon;
  final String? tooltip;
  final int? count;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final pill = HoverBuilder(
      cursor: SystemMouseCursors.click,
      builder: (context, hovered) {
        final color = selected || hovered
            ? AppColors.textPrimary
            : AppColors.textMuted;
        return Semantics(
          button: true,
          selected: selected,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: OpticalControlSurface.tab(
              borderRadius: BorderRadius.circular(6),
              hovered: hovered,
              selected: selected,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              fallbackDecoration: BoxDecoration(
                color: selected
                    ? AppColors.bubbleHover
                    : hovered
                    ? AppColors.hover
                    : null,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon case final icon?) Icon(icon, size: 12, color: color),
                  if (icon != null && labelled) const SizedBox(width: 4),
                  if (labelled)
                    Text(
                      label,
                      style: TextStyle(
                        color: color,
                        fontSize: 12,
                        fontWeight: selected ? FontWeight.w600 : null,
                      ),
                    ),
                  if (count case final count? when count > 0) ...[
                    const SizedBox(width: 4),
                    Text(
                      '$count',
                      style: TextStyle(
                        color: AppColors.textFaint,
                        fontSize: 10.5,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
    return tooltip == null ? pill : Tooltip(message: tooltip, child: pill);
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => HoverBuilder(
    cursor: SystemMouseCursors.click,
    builder: (context, hovered) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
        decoration: BoxDecoration(
          color: active
              ? AppColors.accent.withValues(alpha: 0.16)
              : hovered
              ? AppColors.hover
              : null,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? AppColors.textPrimary : AppColors.textMuted,
            fontSize: 11.5,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    ),
  );
}

class _FilterChipClear extends StatelessWidget {
  const _FilterChipClear({required this.label, required this.onClear});

  final String label;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => HoverBuilder(
    cursor: SystemMouseCursors.click,
    builder: (context, hovered) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onClear,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: AppColors.accent.withValues(alpha: hovered ? 0.22 : 0.14),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                color: AppColors.accent,
                fontSize: 11.5,
                fontFamily: AppFonts.mono,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(width: 4),
            Icon(Codicons.close, size: 11, color: AppColors.accent),
          ],
        ),
      ),
    ),
  );
}

class _MentionChip extends StatelessWidget {
  const _MentionChip({required this.name, this.onTap});

  final String name;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1),
      decoration: BoxDecoration(
        color: AppColors.accent.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        '@$name',
        style: TextStyle(
          color: AppColors.accent,
          fontSize: 11.5,
          fontFamily: AppFonts.mono,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
    if (onTap == null) return chip;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: chip),
    );
  }
}

class _TagPill extends StatelessWidget {
  const _TagPill({required this.label, required this.color, this.icon});

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon case final icon?) ...[
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 3),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}

class _IconActionButton extends StatelessWidget {
  const _IconActionButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.emphasized,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final bool emphasized;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: HoverBuilder(
      cursor: SystemMouseCursors.click,
      builder: (context, hovered) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: hovered
                ? AppColors.accent.withValues(alpha: 0.18)
                : emphasized
                ? AppColors.accent.withValues(alpha: 0.1)
                : null,
            borderRadius: BorderRadius.circular(5),
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 13,
            color: hovered || emphasized
                ? AppColors.accent
                : AppColors.textFaint,
          ),
        ),
      ),
    ),
  );
}

class _WorkerControlDrawer extends StatelessWidget {
  const _WorkerControlDrawer({
    required this.name,
    required this.currentModel,
    required this.models,
    required this.canSwitchModel,
    required this.onSwitchModel,
    required this.paused,
    required this.onTogglePause,
    required this.onKill,
  });

  final String name;
  final String? currentModel;
  final List<KernelOption> models;
  final bool canSwitchModel;
  final ValueChanged<KernelOption> onSwitchModel;
  final bool paused;
  final VoidCallback? onTogglePause;
  final VoidCallback onKill;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      margin: const EdgeInsets.fromLTRB(4, 2, 4, 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: AppColors.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (canSwitchModel && models.isNotEmpty) ...[
            PopupMenuButton<KernelOption>(
              tooltip: '',
              padding: EdgeInsets.zero,
              color: AppColors.surfaceRaised,
              onSelected: onSwitchModel,
              itemBuilder: (context) => [
                for (final model in models)
                  PopupMenuItem<KernelOption>(
                    value: model,
                    height: 30,
                    child: Text(
                      model.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        currentModel ?? l10n.swarmSwitchModel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 11.5,
                        ),
                      ),
                    ),
                    Icon(
                      Codicons.chevronDown,
                      size: 11,
                      color: AppColors.textMuted,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
          ],
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 6,
            runSpacing: 6,
            children: [
              if (onTogglePause case final onTogglePause?)
                _CompactAction(
                  key: ValueKey('swarm-pause-$name'),
                  label: paused ? l10n.swarmGoOn : l10n.swarmPause,
                  icon: paused ? Codicons.debugContinue : Codicons.debugPause,
                  color: AppColors.accent,
                  onTap: onTogglePause,
                ),
              _CompactAction(
                key: ValueKey('swarm-kill-$name'),
                label: l10n.swarmEndWorker,
                icon: Codicons.trash,
                color: AppColors.removed,
                onTap: onKill,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BossComposer extends StatefulWidget {
  const _BossComposer({required this.controller, required this.onSubmit});

  final TextEditingController controller;
  final VoidCallback onSubmit;

  @override
  State<_BossComposer> createState() => _BossComposerState();
}

class _BossComposerState extends State<_BossComposer> {
  String? _error;

  void _submit() {
    try {
      widget.onSubmit();
      if (_error != null) setState(() => _error = null);
    } on SwarmRefusal catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
      decoration: BoxDecoration(
        color: AppColors.background,
        border: Border(top: BorderSide(color: AppColors.partBorder)),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('swarm-boss-input'),
              controller: widget.controller,
              onSubmitted: (_) => _submit(),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              style: TextStyle(color: AppColors.textPrimary, fontSize: 12),
              decoration: InputDecoration(
                isDense: true,
                hintText: l10n.swarmBossInputHint,
                errorText: _error,
                errorMaxLines: 3,
                hintStyle: TextStyle(color: AppColors.textFaint, fontSize: 12),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                filled: true,
                fillColor: AppColors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(7),
                  borderSide: BorderSide(color: AppColors.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(7),
                  borderSide: BorderSide(color: AppColors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(7),
                  borderSide: BorderSide(color: AppColors.accent),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IdeButton(
            key: const ValueKey('swarm-boss-send'),
            label: l10n.swarmSend,
            icon: Codicons.send,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}

class _CompactAction extends StatelessWidget {
  const _CompactAction({
    super.key,
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => HoverBuilder(
    cursor: SystemMouseCursors.click,
    builder: (context, hovered) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: hovered ? 0.22 : 0.13),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: color.withValues(alpha: 0.34)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 4),
            Icon(icon, size: 12, color: color),
          ],
        ),
      ),
    ),
  );
}

/// [at] in short: its time today, else its day too.
String _formatTime(DateTime at) {
  String two(int n) => '$n'.padLeft(2, '0');
  final time = '${two(at.hour)}:${two(at.minute)}';
  return DateUtils.isSameDay(at, DateTime.now())
      ? time
      : '${at.month}/${at.day} $time';
}
