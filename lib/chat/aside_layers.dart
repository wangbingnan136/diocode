import 'package:flutter/material.dart';

import 'agent_view.dart';

/// A conversation asked beside another (`/btw`) over that one, as a
/// subagent's is over its session's (see [ConversationLayer]): it comes in
/// from the right as the one under it fades out to the left, and goes back
/// the way it came. The one under stays built, scrolled where it was.
///
/// Built anew as either shows (keyed by it): [over] comes in when
/// [entering]; [leaving], a deeper aside shown just before, goes over the
/// active layer ([over] when nested, else [under]) so the active chat stays
/// in its slot across rebuilds.
class AsideLayers extends StatefulWidget {
  const AsideLayers({
    super.key,
    required this.under,
    this.over,
    this.entering = false,
    this.leaving,
    this.leavingToken,
    this.canKeepLeaving,
  });

  /// The conversation the aside was asked beside.
  final Widget under;

  /// The aside shown over it; none while [under] itself is the active view.
  final Widget? over;

  /// Whether [over] comes in, from [under] shown just before; else it is
  /// there at once.
  final bool entering;

  /// A deeper aside shown just before, going back; read once.
  final Widget? leaving;

  /// Token identifying [leaving], passed to [canKeepLeaving] on rebuilds so a
  /// leaving conversation opened in another pane yields its GlobalKey at once.
  final Object? leavingToken;
  final bool Function(Object token)? canKeepLeaving;

  @override
  State<AsideLayers> createState() => _AsideLayersState();
}

class _AsideLayersState extends State<AsideLayers>
    with TickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: ConversationLayer.duration,
    value: widget.over != null && !widget.entering ? 1 : 0,
  );
  late final CurvedAnimation _animation = ConversationLayer.curve(_controller);
  late final AnimationController _leaveController = AnimationController(
    vsync: this,
    duration: ConversationLayer.duration,
  );
  late final CurvedAnimation _leaveAnimation = ConversationLayer.curve(
    _leaveController,
  );

  /// The aside going back, until it has gone.
  Widget? _leaving;
  Object? _leavingToken;

  void _clearLeaving() {
    _leaving = null;
    _leavingToken = null;
    _leaveController.stop();
  }

  void _startLeaving(Widget leaving, Object? token) {
    _leaving = leaving;
    _leavingToken = token;
    _leaveController
      ..value = 1
      ..reverse().whenComplete(() {
        if (mounted && identical(_leaving, leaving)) {
          setState(() {
            _leaving = null;
            _leavingToken = null;
          });
        }
      });
  }

  @override
  void initState() {
    super.initState();
    if (widget.over != null && widget.entering) {
      _controller.forward();
    }
    if (widget.leaving case final leaving?) {
      _startLeaving(leaving, widget.leavingToken);
    }
  }

  @override
  void didUpdateWidget(AsideLayers oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_leaving != null &&
        _leavingToken != null &&
        widget.canKeepLeaving != null &&
        !widget.canKeepLeaving!(_leavingToken!)) {
      _clearLeaving();
    }
    if (widget.over != null) {
      if (oldWidget.over == null) {
        if (widget.entering) {
          _clearLeaving();
          _controller
            ..value = 0
            ..forward();
        } else {
          _controller.value = 1;
        }
      } else if (!_controller.isAnimating) {
        _controller.value = 1;
      }
    } else if (oldWidget.over != null) {
      _controller.value = 0;
    }
    if (widget.leaving case final leaving? when oldWidget.leaving == null) {
      _startLeaving(leaving, widget.leavingToken);
    }
  }

  @override
  void dispose() {
    _leaveAnimation.dispose();
    _leaveController.dispose();
    _animation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final over = widget.over;
    var leaving = _leaving;
    if (leaving != null &&
        _leavingToken != null &&
        widget.canKeepLeaving != null &&
        !widget.canKeepLeaving!(_leavingToken!)) {
      _leaving = null;
      _leavingToken = null;
      leaving = null;
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        ConversationLayer(
          entrance: kAlwaysCompleteAnimation,
          cover: over != null
              ? _animation
              : (leaving != null ? _leaveAnimation : null),
          interactive: over == null,
          child: widget.under,
        ),
        if (over != null)
          ConversationLayer(
            entrance: _animation,
            cover: leaving != null ? _leaveAnimation : null,
            interactive: true,
            child: over,
          ),
        if (leaving != null)
          ConversationLayer(
            entrance: _leaveAnimation,
            interactive: false,
            child: leaving,
          ),
      ],
    );
  }
}
