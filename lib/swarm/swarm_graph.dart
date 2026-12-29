import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/theme_optical_widgets.dart';
import '../theme/thickness_border.dart';
import '../theme/workbench_theme.dart' show themeColors;
import '../workspace/workspace.dart';
import 'swarm_board.dart';
import 'swarm_member_view.dart';
import 'swarm_replay_bar.dart';
import 'swarm_runtime.dart';

/// A swarm as who talks to whom: a card for each member, the edge of those at
/// work alight, and an arrow to each it called on; under it, the way back
/// through all that was said ([SwarmReplayBar]). It is dragged and zoomed as a
/// map is, and so is each card. All of it is upstream's, its orchestrator's
/// graph, written anew for the board.
class SwarmGraph extends StatefulWidget {
  const SwarmGraph({
    super.key,
    required this.swarm,
    required this.members,
    required this.calls,
    required this.here,
    required this.onOpen,
  });

  final Swarm swarm;

  /// The lead first.
  final List<SwarmMemberView> members;

  /// [SwarmBoard.calls], of all its posts.
  final Map<(String, String), ({int named, int all})> calls;

  /// The member whose conversation this is beside.
  final String here;
  final ValueChanged<AgentThread> onOpen;

  @override
  State<SwarmGraph> createState() => _SwarmGraphState();
}

/// The post shown as the graph is replayed: whose, and whom it calls on.
typedef _Told = ({String from, Set<String> to, bool done});

class _SwarmGraphState extends State<SwarmGraph> {
  /// How far each card was dragged from its place, the last one last, by
  /// swarm: kept from one member's conversation to another's, until the app
  /// closes.
  static final _draggedIn = Expando<Map<String, Offset>>();
  Map<String, Offset> get _dragged => _draggedIn[widget.swarm] ??= {};

  final _camera = TransformationController();

  /// The member pointed at: its own arrows stand out.
  String? _hovered;

  /// The one whose card is being dragged; and how often one was.
  String? _held;
  int _drags = 0;

  /// How many of the posts it shows, as it was then; null for as it is now.
  int? _at;
  Timer? _playing;

  /// What the rest was made for: made again only for another room, member,
  /// call or place, not as members begin and end their turns.
  Object? _madeFor;
  late SwarmGraphLayout _layout;
  late Map<String, Rect> _cards;
  late List<_Arrow> _arrows;
  late Map<String, ({int posts, int toAll})> _said;
  _Told? _told;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) _stop();
  }

  @override
  void dispose() {
    _stop();
    _camera.dispose();
    super.dispose();
  }

  void _stop() {
    _playing?.cancel();
    _playing = null;
  }

  void _show(int? at) => setState(() {
    _stop();
    _at = at;
  });

  /// Goes on by itself from the post shown; from the first, where that is the
  /// last.
  void _play() => setState(() {
    if (_playing != null) return _stop();
    int count() => widget.swarm.board.posts.length;
    final at = _at ?? 0;
    _at = at == 0 || at >= count() ? 1 : at;
    if (_at! >= count()) return;
    _playing = Timer.periodic(const Duration(milliseconds: 900), (_) {
      setState(() => _at = _at! + 1);
      if (_at! >= count()) _stop();
    });
  });

  void _drag(String name, Offset by) => setState(() {
    _held = name;
    _dragged[name] = (_dragged.remove(name) ?? Offset.zero) + by;
    _drags++;
  });

  /// Lets go of the [i]th card, [name]'s: what it was dragged past the edge is
  /// not kept.
  void _drop(int i, String name) {
    if (_held != name) return;
    // Not [_cards]: it may have come and gone within a frame.
    final place = _layout.cards[i];
    setState(() {
      _held = null;
      _dragged[name] =
          _layout.within(place.shift(_dragged[name]!)).topLeft - place.topLeft;
    });
  }

  void _reset() => setState(() {
    _camera.value = Matrix4.identity();
    _dragged.clear();
    _drags++;
  });

  void _make(Size room) {
    final names = [for (final shown in widget.members) shown.member.name];
    final madeFor = (widget.calls, _at, names.join(' '), room, _drags);
    if (madeFor == _madeFor) return;
    _madeFor = madeFor;
    final board = widget.swarm.board;
    final at = _at;

    _layout = SwarmGraphLayout(names.length - 1, room);
    _cards = {
      for (final (i, name) in names.indexed)
        name: _layout.within(
          _layout.cards[i].shift(_dragged[name] ?? Offset.zero),
        ),
    };

    final post = at == null || at == 0 ? null : board.posts[at - 1];
    _told = post == null
        ? null
        : (from: post.agent, to: board.reached(post), done: post.isDone);
    _said = {};
    for (final post in board.posts.take(at ?? board.posts.length)) {
      final (:posts, :toAll) = _said[post.agent] ?? (posts: 0, toAll: 0);
      _said[post.agent] = (
        posts: posts + 1,
        toAll: toAll + (board.calledOn(post).contains('all') ? 1 : 0),
      );
    }

    final calls = at == null ? widget.calls : board.calls(at);
    _arrows = [
      for (final MapEntry(key: (from, to), :value) in calls.entries)
        _Arrow(
          from,
          to,
          value.named,
          value.all,
          _cards,
          inRows: _layout.inRows,
          answered: calls.containsKey((to, from)),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(child: LayoutBuilder(builder: _canvas)),
      Divider(height: 1, thickness: 1, color: AppColors.partBorder),
      _caption(context.l10n),
      SwarmReplayBar(
        count: widget.swarm.board.posts.length,
        at: _at,
        playing: _playing != null,
        onShow: _show,
        onPlay: _play,
      ),
    ],
  );

  Widget _canvas(BuildContext context, BoxConstraints room) {
    _make(room.biggest);
    final text = DefaultTextStyle.of(context).style;
    // Those dragged over the others, to be taken hold of again.
    final order = [
      for (final (i, member) in widget.members.indexed)
        if (!_dragged.containsKey(member.member.name)) (i, member),
      for (final name in _dragged.keys)
        for (final (i, member) in widget.members.indexed)
          if (member.member.name == name) (i, member),
    ];
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(
            painter: _DotGrid(_camera, AppColors.text.withValues(alpha: 0.1)),
          ),
          InteractiveViewer(
            transformationController: _camera,
            boundaryMargin: const EdgeInsets.all(240),
            minScale: 0.5,
            maxScale: 3,
            child: FittedBox(
              child: CustomPaint(
                painter: _ArrowPainter(_arrows, _hovered, _told, text),
                foregroundPainter: _ArrowPainter(
                  _arrows,
                  _hovered,
                  _told,
                  text,
                  ends: true,
                ),
                child: SizedBox.fromSize(
                  size: _layout.size,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      for (final (i, member) in order)
                        Positioned.fromRect(
                          key: ValueKey(member.member.name),
                          rect: _cards[member.member.name]!,
                          child: _card(i, member),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            right: 12,
            bottom: 8,
            child: _Zoom(
              camera: _camera,
              scale: _layout.scale,
              dragged: _dragged.isNotEmpty,
              onReset: _reset,
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(int i, SwarmMemberView member) {
    final name = member.member.name;
    final thread = member.thread;
    final live = _at == null;
    final tells = _told?.from == name;
    return _MemberCard(
      key: ValueKey('swarm-card-$name'),
      member: member,
      live: live,
      said: _said[name] ?? (posts: 0, toAll: 0),
      here: name == widget.here,
      raised: name == _hovered || (live ? name == widget.here : tells),
      lit: tells || (_told?.to.contains(name) ?? false),
      held: name == _held,
      onHover: (over) => setState(() {
        if (over) {
          _hovered = name;
        } else if (_hovered == name) {
          _hovered = null;
        }
      }),
      onOpen: thread == null || name == widget.here
          ? null
          : () => widget.onOpen(thread),
      onDrag: (by) => _drag(name, by),
      onDrop: () => _drop(i, name),
    );
  }

  /// The post shown, or the last there is, in one line.
  Widget _caption(AppLocalizations l10n) {
    final board = widget.swarm.board;
    final post = switch (_at) {
      null => board.posts.lastOrNull,
      0 => null,
      final at => board.posts[at - 1],
    };
    String name(String name) => switch (name) {
      SwarmBoard.coordinator => l10n.swarmLead,
      SwarmBoard.user => l10n.swarmYou,
      _ => name,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 7, 14, 1),
      child: Text(
        post == null
            ? l10n.swarmReplayStart(board.posts.length)
            : [
                '#${post.seq} ${name(post.agent)}',
                if (board.calledOn(post) case final called
                    when called.isNotEmpty)
                  '→ ${[for (final to in called) '@${name(to)}'].join(' ')}',
                post.summary,
              ].join('  '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: _at == null ? AppColors.textMuted : AppColors.textPrimary,
          fontSize: 11.5,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// Where the cards of a lead and its workers go in a room: the workers in
/// columns beside the lead, or in rows under it where all of it is a good
/// deal larger that way (a narrow panel). As many columns or rows as leave it
/// largest, the fewest of those.
@visibleForTesting
class SwarmGraphLayout {
  factory SwarmGraphLayout(int workers, Size view) {
    final beside = SwarmGraphLayout._of(workers, view, inRows: false);
    final under = SwarmGraphLayout._of(workers, view, inRows: true);
    return under.scale > beside.scale * 1.25 ? under : beside;
  }

  factory SwarmGraphLayout._of(int workers, Size view, {required bool inRows}) {
    final reach = inRows ? 44.0 : 66.0;
    var (scale, taken, each) = (0.0, Size.zero, 1);
    for (var lines = 1; lines <= math.max(1, workers); lines++) {
      final inLine = math.max(1, (workers / lines).ceil());
      final (across, down) = inRows ? (inLine, lines + 1) : (lines + 1, inLine);
      final needs = Size(
        across * card.width +
            (across - 1) * (inRows ? _gap : reach) +
            2 * _around,
        down * card.height + (down - 1) * (inRows ? reach : _gap) + 2 * _around,
      );
      final fits = math.min(
        1.0,
        math.min(view.width / needs.width, view.height / needs.height),
      );
      if (fits > scale) (scale, taken, each) = (fits, needs, inLine);
    }
    // None yet, as the panel opens.
    final size = scale == 0 ? taken : view / scale;
    final center = size.center(Offset.zero);
    final first = center - taken.center(Offset.zero);

    /// The [place]th of [count] in the [line]th column or row.
    Rect at(int line, int place, int count) {
      final off = place - (count - 1) / 2;
      return Rect.fromCenter(
        center: inRows
            ? Offset(
                center.dx + off * (card.width + _gap),
                first.dy +
                    _around +
                    card.height / 2 +
                    line * (card.height + reach),
              )
            : Offset(
                first.dx +
                    _around +
                    card.width / 2 +
                    line * (card.width + reach),
                center.dy + off * (card.height + _gap),
              ),
        width: card.width,
        height: card.height,
      );
    }

    return SwarmGraphLayout._(
      [
        at(0, 0, 1),
        for (var i = 0; i < workers; i++)
          at(i ~/ each + 1, i % each, math.min(each, workers - i + i % each)),
      ],
      size,
      scale,
      inRows,
    );
  }

  const SwarmGraphLayout._(this.cards, this.size, this.scale, this.inRows);

  static const card = Size(168, 52);
  static const _gap = 20.0;

  /// Room for the arrows that go round the outside.
  static const _around = 34.0;

  /// The lead's first, in the middle of [size]: the room, as large as the
  /// cards see it.
  final List<Rect> cards;
  final Size size;

  /// How large they show in the room: 1 at most.
  final double scale;
  final bool inRows;

  /// [card], wholly in the room: out of it, it could not be taken hold of.
  Rect within(Rect card) => Rect.fromLTWH(
    card.left.clamp(0.0, math.max(0.0, size.width - card.width)),
    card.top.clamp(0.0, math.max(0.0, size.height - card.height)),
    card.width,
    card.height,
  );
}

/// A call drawn: from the edge of one card to the edge of another.
class _Arrow {
  factory _Arrow(
    String from,
    String to,
    int named,
    int all,
    Map<String, Rect> cards, {
    required bool inRows,
    required bool answered,
  }) {
    final (a, b) = (cards[from]!, cards[to]!);
    final (out, into) = _sides(a, b, cards.values, inRows: inRows);
    Offset edge(Rect card, Offset side) =>
        card.center +
        Offset(side.dx * card.width / 2, side.dy * card.height / 2);
    final ends = (edge(a, out), edge(b, into));
    // From the ring at one end to the ring at the other.
    final start = ends.$1 + out * 3.5;
    final tip = ends.$2 + into * 4;
    final way = tip - start;
    final far = way.distance;
    // Round something, or straight there. Two that call on each other have
    // an arrow each, beside one another.
    final round = out == into;
    final bend = !round
        ? math.min(far * 0.42, 96.0)
        : !answered
        ? 30.0
        : from.compareTo(to) < 0
        ? 38.0
        : 16.0;
    final aside = round || !answered
        ? Offset.zero
        : Offset(-way.dy, way.dx) / far * (far * 0.16).clamp(16.0, 28.0);
    final first = start + out * bend + aside;
    final last = tip + into * bend + aside;
    final angle = (tip - last).direction;
    final line = Path()
      ..moveTo(start.dx, start.dy)
      ..cubicTo(first.dx, first.dy, last.dx, last.dy, tip.dx, tip.dy);
    // Dashed, where never by name.
    final drawn = named == 0 ? _dashes(line) : line;
    return _Arrow._(from, to, named, named + all, ends, drawn, [
      tip - Offset.fromDirection(angle - 0.5, 5.6),
      tip,
      tip - Offset.fromDirection(angle + 0.5, 5.6),
    ], (start + tip) * 0.125 + (first + last) * 0.375);
  }

  const _Arrow._(
    this.from,
    this.to,
    this.named,
    this.count,
    this.ends,
    this.line,
    this.head,
    this.middle,
  );

  final String from, to;

  /// How often by name, and in all.
  final int named, count;
  final (Offset, Offset) ends;
  final Path line;
  final List<Offset> head;
  final Offset middle;

  static Path _dashes(Path line) {
    final dashes = Path();
    for (final part in line.computeMetrics()) {
      for (var at = 0.0; at < part.length; at += 8) {
        dashes.addPath(part.extractPath(at, at + 4.5), Offset.zero);
      }
    }
    return dashes;
  }

  /// The side of [from] it leaves by and the side of [to] it comes in by, as
  /// steps out of the card: across the room between two columns, or over the
  /// cards between two of one row; in one column, round its right, or straight
  /// where there is room for that. Turned for a graph in rows.
  static (Offset, Offset) _sides(
    Rect from,
    Rect to,
    Iterable<Rect> cards, {
    required bool inRows,
  }) {
    if (inRows) {
      Rect turned(Rect card) =>
          Rect.fromLTRB(card.top, card.left, card.bottom, card.right);
      final (out, into) = _sides(
        turned(from),
        turned(to),
        cards.map(turned),
        inRows: false,
      );
      return (Offset(out.dy, out.dx), Offset(into.dy, into.dx));
    }
    const right = Offset(1, 0), up = Offset(0, -1);
    // What is between the two, side by side or one over the other.
    final across = Rect.fromLTRB(
      math.min(from.right, to.right),
      math.min(from.center.dy, to.center.dy) - 1,
      math.max(from.left, to.left),
      math.max(from.center.dy, to.center.dy) + 1,
    );
    final down = Rect.fromLTRB(
      math.min(from.center.dx, to.center.dx) - 1,
      math.min(from.bottom, to.bottom),
      math.max(from.center.dx, to.center.dx) + 1,
      math.max(from.top, to.top),
    );
    if (across.width < 12) {
      if (down.height < 36 || cards.any(down.overlaps)) return (right, right);
      return from.top < to.top ? (-up, up) : (up, -up);
    }
    if (across.height < from.height * 0.75 && cards.any(across.overlaps)) {
      return (up, up);
    }
    return from.left < to.left ? (right, -right) : (-right, right);
  }
}

/// The arrows, behind the cards; or their [ends], rings on the cards' edges.
class _ArrowPainter extends CustomPainter {
  _ArrowPainter(
    this.arrows,
    this.hovered,
    this.told,
    this.text, {
    this.ends = false,
  });

  final List<_Arrow> arrows;

  /// Whose arrows stand out: those of the post shown; without one, those of
  /// the member pointed at.
  final _Told? told;
  final String? hovered;

  /// What a count is written in.
  final TextStyle text;
  final bool ends;

  final Color _line = AppColors.textMuted;
  late final Color _lit = told?.done ?? false
      ? AppColors.added
      : AppColors.accent;
  final Color _fill = AppColors.bubbleFill;

  bool _isLit(_Arrow arrow) => switch (told) {
    (:final from, :final to, done: _) =>
      arrow.from == from && to.contains(arrow.to),
    null => arrow.from == hovered || arrow.to == hovered,
  };

  @override
  void paint(Canvas canvas, Size size) {
    // Those that stand out over the rest.
    final faint = told != null || hovered != null;
    for (final lit in [false, true]) {
      for (final arrow in arrows) {
        if (_isLit(arrow) != lit) continue;
        final color = lit
            ? _lit
            : _line.withValues(
                alpha: faint
                    ? 0.16
                    : arrow.named == 0
                    ? 0.38
                    : 0.55,
              );
        ends ? _paintEnds(canvas, arrow, color) : _paint(canvas, arrow, color);
      }
    }
  }

  void _paint(Canvas canvas, _Arrow arrow, Color color) {
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3 + (arrow.named - 1).clamp(0, 4) * 0.3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas
      ..drawPath(arrow.line, pen)
      ..drawPoints(PointMode.polygon, arrow.head, pen);
    if (arrow.count == 1) return;
    final count = TextPainter(
      text: TextSpan(
        text: '${arrow.count}',
        style: text.copyWith(
          color: color,
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          height: 1.2,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final pill = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: arrow.middle,
        width: math.max(16, count.width + 8),
        height: 15,
      ),
      const Radius.circular(8),
    );
    canvas
      ..drawRRect(pill, Paint()..color = _fill)
      ..drawRRect(pill, pen..strokeWidth = 0.8);
    count
      ..paint(canvas, arrow.middle - count.size.center(Offset.zero))
      ..dispose();
  }

  void _paintEnds(Canvas canvas, _Arrow arrow, Color color) {
    for (final end in [arrow.ends.$1, arrow.ends.$2]) {
      canvas
        ..drawCircle(end, 3.5, Paint()..color = _fill)
        ..drawCircle(
          end,
          3,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
    }
  }

  @override
  bool shouldRepaint(_ArrowPainter old) =>
      !identical(old.arrows, arrows) ||
      old.hovered != hovered ||
      old.told != told ||
      old.text != text ||
      old._line != _line ||
      old._lit != _lit ||
      old._fill != _fill;
}

/// The dots the graph lies on, going along as it is dragged and zoomed.
class _DotGrid extends CustomPainter {
  _DotGrid(this.camera, this.color) : super(repaint: camera);

  final TransformationController camera;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final step = 22 * camera.value.getMaxScaleOnAxis();
    final from = camera.value.getTranslation();
    canvas.drawPoints(
      PointMode.points,
      [
        for (var x = from.x % step; x < size.width; x += step)
          for (var y = from.y % step; y < size.height; y += step) Offset(x, y),
      ],
      Paint()
        ..color = color
        ..strokeWidth = 2.1
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_DotGrid old) => old.color != color;
}

/// How large the graph shows; and once it, or a card, was dragged or zoomed,
/// the way back.
class _Zoom extends StatelessWidget {
  const _Zoom({
    required this.camera,
    required this.scale,
    required this.dragged,
    required this.onReset,
  });

  final TransformationController camera;
  final double scale;
  final bool dragged;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    TextStyle style(Color color) => TextStyle(
      color: color,
      fontSize: 10.5,
      fontWeight: FontWeight.w500,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return ListenableBuilder(
      listenable: camera,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dragged || !camera.value.isIdentity())
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onReset,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Text(
                    context.l10n.swarmResetView,
                    style: style(AppColors.accent),
                  ),
                ),
              ),
            ),
          Text(
            '${(scale * camera.value.getMaxScaleOnAxis() * 100).round()}%',
            style: style(AppColors.textFaint),
          ),
        ],
      ),
    );
  }
}

class _MemberCard extends StatelessWidget {
  const _MemberCard({
    super.key,
    required this.member,
    required this.live,
    required this.said,
    required this.here,
    required this.raised,
    required this.lit,
    required this.held,
    required this.onHover,
    required this.onDrag,
    required this.onDrop,
    this.onOpen,
  });

  final SwarmMemberView member;

  /// As it is now, with what it is at; else as it was at the post shown,
  /// [lit] where that is its own or calls on it.
  final bool live, lit;

  /// How many posts are its own by then, and how many of them call on all.
  final ({int posts, int toAll}) said;
  final bool here, raised, held;
  final ValueChanged<bool> onHover;
  final ValueChanged<Offset> onDrag;
  final VoidCallback onDrop;
  final VoidCallback? onOpen;

  /// Not two fingers on a trackpad: they move all of the graph.
  static const _dragging = {
    PointerDeviceKind.mouse,
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
  };

  static const _radius = BorderRadius.all(Radius.circular(11));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mark = live ? member.mark(11.5) : null;
    final works = live && member.works;
    final fill = AppColors.bubbleFill;
    Widget card = OpticalControlSurface(
      tier: OpticalControlTier.glass,
      hovered: raised,
      borderRadius: _radius,
      width: double.infinity,
      height: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      fallbackDecoration: ThicknessBorderDecoration.fromSurface(
        color: raised ? Color.alphaBlend(AppColors.bubbleHover, fill) : fill,
        borderRadius: 11,
        isDark: dark,
        emphasized: raised,
        // At rest it has no mark, nor a color of its own.
        tint: lit
            ? AppColors.accent
            : mark == null
            ? null
            : member.color,
        tintStrength: 0.65,
      ),
      child: _face(l10n, mark),
    );
    card = DecoratedBox(
      decoration: BoxDecoration(
        // A theme may have the card itself let the arrows behind it through.
        color: AppColors.code,
        borderRadius: _radius,
        boxShadow: [
          if (works && !themeColors.highContrast)
            BoxShadow(
              color: member.color.withValues(alpha: dark ? 0.2 : 0.14),
              blurRadius: 18,
              spreadRadius: -5,
            ),
        ],
      ),
      // As it was then, it had not ended yet.
      child: live && member.member.killed
          ? Opacity(opacity: 0.48, child: card)
          : OpticalRunningBorder(
              running: works,
              focused: false,
              alwaysActive: true,
              accentColor: member.color,
              drawBaseRim: false,
              sweepPeriod: const Duration(seconds: 3),
              borderRadius: _radius,
              child: card,
            ),
    );
    return Tooltip(
      message: [
        if (live) member.doing,
        // In full: there is not always the room on the card.
        if (member.model.isNotEmpty) member.model,
        if (here) l10n.swarmHere,
        ?member.member.branch,
        ?member.member.failure,
      ].join('\n'),
      child: MouseRegion(
        cursor: held
            ? SystemMouseCursors.grabbing
            : onOpen == null
            ? SystemMouseCursors.grab
            : SystemMouseCursors.click,
        onEnter: (_) => onHover(true),
        onExit: (_) => onHover(false),
        child: Semantics(
          button: onOpen != null,
          child: GestureDetector(
            onTap: onOpen,
            supportedDevices: _dragging,
            dragStartBehavior: DragStartBehavior.down,
            onPanUpdate: (drag) => onDrag(drag.delta),
            onPanEnd: (_) => onDrop(),
            onPanCancel: onDrop,
            child: card,
          ),
        ),
      ),
    );
  }

  Widget _face(AppLocalizations l10n, Widget? mark) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Row(
        children: [
          member.icon(13.5),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              member.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                height: 1.2,
              ),
            ),
          ),
          if (mark != null) ...[const SizedBox(width: 5), mark],
        ],
      ),
      const SizedBox(height: 4),
      Row(
        children: [
          Expanded(
            child: Text(
              member.model,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppColors.textMuted,
                fontSize: 10.5,
                height: 1.2,
              ),
            ),
          ),
          if (said.posts > 0) ...[
            const SizedBox(width: 4),
            _count(
              said.toAll > 0
                  ? '@all ${said.toAll}'
                  : l10n.swarmPosts(said.posts),
              told: said.toAll > 0,
            ),
          ],
        ],
      ),
    ],
  );

  /// How often it called on all, on a pill; else how many posts it has.
  Widget _count(String text, {required bool told}) => Container(
    padding: told ? const EdgeInsets.symmetric(horizontal: 4.5) : null,
    decoration: told
        ? BoxDecoration(
            color: AppColors.accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(999),
          )
        : null,
    child: Text(
      text,
      style: TextStyle(
        color: told ? AppColors.accent : AppColors.textFaint,
        fontSize: told ? 9 : 9.5,
        fontWeight: told ? FontWeight.w600 : null,
        fontFeatures: const [FontFeature.tabularFigures()],
        height: 1.3,
      ),
    ),
  );
}
