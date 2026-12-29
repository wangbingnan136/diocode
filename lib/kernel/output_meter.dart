import 'dart:math' as math;

import '../conversation/chat_models.dart';

/// Meters what a turn's model writes as it streams: how much so far, and how
/// fast on average.
///
/// Its tokens are known as each message ends; until then they are guessed
/// from the text, and the guess is kept in line with the counts of the
/// messages before.
///
/// The speed is the turn's tokens so far over the time they took (they come
/// in fits: the last few seconds alone say little), on a clock that runs only
/// while a message writes: from the start of its first block of text or tool
/// call ([startBlock]; else its first delta) to its last delta, the turn's
/// messages one after another, the waits between them (a tool running, a
/// request) left out. A turn of short messages, a line and a tool call each,
/// is timed all the same; so is a tool call whose input comes all at once as
/// it ends, as BaoCode's proxy sends an OpenAI upstream's. Not the deltas
/// that came with that start: the upstream holds back what the model writes
/// until it sends anything (a tool call's input, a thought), and those tokens
/// came out of no time we see. Nor before it has written for [warmUp] in all:
/// as short as that says nothing of the pace. Thoughts do not count, their
/// text being but a summary, if any.
///
/// An agent whose deltas show but part of what its model writes, and which
/// counts by the request instead ([count]), is timed by those counts alone.
class OutputMeter {
  OutputMeter({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  static const warmUp = Duration(seconds: 1);

  /// Deltas this close to a message's first came with it: what the
  /// upstream held back.
  static const _burst = Duration(milliseconds: 50);

  /// Tokens [text] is likely to be: a third of its ASCII characters, and
  /// more than one each for the others (Han, mostly), as Claude's tokenizer
  /// cuts them.
  static double estimateTokens(String text) {
    var ascii = 0;
    var other = 0;
    for (final rune in text.runes) {
      rune < 0x80 ? ascii++ : other++;
    }
    return ascii / 3 + other * 1.3;
  }

  /// Tokens of the messages ended, as counted.
  int _counted = 0;

  /// The message under way's, guessed: all of it, and what is timed.
  double _guessed = 0;
  double _timed = 0;

  /// What of [_guessed] is its thoughts'.
  double _thought = 0;

  /// The counts of the timed tokens to their guesses, the turn so far; and
  /// what the turn before made of them, each model cutting text its own way.
  double _countedTimed = 0;
  double _guessedTimed = 0;
  double _ratioBefore = 1;

  /// The time written, on the clock that runs only while a message writes:
  /// of the messages ended.
  Duration _written = Duration.zero;

  /// When the message under way began to write, and its last delta,
  /// while it has.
  DateTime? _first;
  DateTime? _last;

  /// The tokens timed, the bursts left out: the turn's messages', and the one
  /// under way's, guessed.
  double _sampled = 0;
  double _sampling = 0;

  /// The turn's tokens as last told ([count]); null where they are not. Those
  /// of requests seen to write, and the time these took.
  int? _told;
  int _toldTimed = 0;
  Duration _toldTime = Duration.zero;

  /// When the request under way first wrote.
  DateTime? _request;

  /// The speed by the counts, a turn's until the next one has its own.
  double? _pace;

  /// Active writing clock and non-burst tokens across *all* streamed deltas
  /// (including thoughts), for [estimatedSpeed] before [averageSpeed] is known.
  Duration _anyWritten = Duration.zero;
  DateTime? _anyFirst;
  DateTime? _anyLast;
  double _anySampled = 0;

  /// Minimum active streaming span before estimating from active pace.
  static const _estimateWarmUp = Duration(milliseconds: 300);

  /// The guess's correction: counted over guessed, within reason.
  double get _ratio => _guessedTimed < 50
      ? _ratioBefore
      : (_countedTimed / _guessedTimed).clamp(0.5, 2).toDouble();

  /// A turn begins: nothing written yet.
  void begin() {
    _startMessage();
    _written = Duration.zero;
    _sampled = 0;
    _counted = 0;
    _ratioBefore = _ratio;
    _countedTimed = _guessedTimed = 0;
    _told = _request = null;
    _toldTimed = 0;
    _toldTime = Duration.zero;
    _anyWritten = Duration.zero;
    _anyFirst = _anyLast = null;
    _anySampled = 0;
  }

  /// A message begins (any it did not end gave way).
  void startMessage() => _startMessage();

  /// A block of text or a tool call begins: the message writes from here,
  /// whenever its deltas come.
  void startBlock() {
    if (_first != null) return;
    _first = _last = _clock();
  }

  /// The one before is timed at [scale] tokens to each guessed.
  void _startMessage([double? scale]) {
    _sampled += _sampling * (scale ?? _ratio);
    _sampling = 0;
    if ((_first, _last) case (final first?, final last?)) {
      _written += last.difference(first);
    }
    _first = _last = null;
    if ((_anyFirst, _anyLast) case (final first?, final last?)) {
      _anyWritten += last.difference(first);
    }
    _anyFirst = _anyLast = null;
    _guessed = _timed = _thought = 0;
  }

  /// [text] came, of the text or a tool call's input; or, not [timed], of a
  /// thought.
  void streamed(String text, {bool timed = true}) {
    final tokens = estimateTokens(text);
    _guessed += tokens;
    if (tokens == 0) return;
    final now = _clock();
    _request ??= now;
    final anyFirst = _anyFirst ??= now;
    _anyLast = now;
    if (now.difference(anyFirst) >= _burst) _anySampled += tokens;
    if (!timed) {
      _thought += tokens;
      return;
    }
    _timed += tokens;
    final first = _first ??= now;
    _last = now;
    // Within [_burst] of its start: of what was held back. Only there:
    // deltas as close all along are the model writing fast.
    if (now.difference(first) >= _burst) _sampling += tokens;
  }

  /// The thoughts of the message under way come to [tokens], by the model's
  /// own estimate: their text may be a summary of them, or empty.
  void thought(int tokens) {
    if (tokens <= _thought) return;
    _guessed += tokens - _thought;
    _thought = tokens.toDouble();
  }

  /// A request begins to write, though it may show nothing of it for now (a
  /// thought): timed from here, for an agent that counts by the request.
  void beginRequest() => _request ??= _clock();

  /// The turn has written [total] tokens by the end of a request, those no
  /// delta showed (most of a thought, a tool call's input) among them; 0 as it
  /// begins, for an agent that will tell.
  void count(int total) {
    final told = _told ?? 0;
    if (_request case final since? when total > told) {
      _toldTimed += total - told;
      _toldTime += _clock().difference(since);
    }
    _request = null;
    _told = _counted = total;
    _guessed = _timed = _thought = 0;
    _pace = averageSpeed ?? _pace;
  }

  static double _seconds(Duration time) => time.inMicroseconds / 1e6;

  /// The message ended, having written [tokens] in all as counted (null:
  /// not counted), [written] of them its text and tool calls (null: not
  /// told apart from its thoughts).
  void endMessage({int? tokens, int? written}) {
    _counted += tokens ?? (_guessed * _ratio).round();
    if (written != null && _timed > 0) {
      _countedTimed += written;
      _guessedTimed += _timed;
      _startMessage(written / _timed);
    } else {
      _startMessage();
    }
  }

  /// Fallback estimated speed (tok/s) while [averageSpeed] is not known yet
  /// (e.g. while only thoughts or short bursts have arrived): the active
  /// streaming pace, tool waits left out, once >= 300 ms. Of an agent that
  /// tells its counts, the turn's before.
  double? get estimatedSpeed {
    if (averageSpeed != null) return null;
    if (_told != null) return _pace;
    var active = _anyWritten;
    if ((_anyFirst, _anyLast) case (final first?, final last?)) {
      active += last.difference(first);
    }
    return active >= _estimateWarmUp && _anySampled >= 10
        ? _anySampled * _ratio / _seconds(active)
        : null;
  }

  /// What is written so far, and how fast on average.
  TurnOutput get output {
    var tokens = _counted + (_guessed * _ratio).round();
    // More than its deltas show: as much as it writes in that time.
    if ((_told, _request, _pace) case (
      final told?,
      final since?,
      final pace?,
    )) {
      final unseen = pace * _seconds(_clock().difference(since));
      tokens = math.max(tokens, told + unseen.round());
    }
    return TurnOutput(
      tokens: tokens,
      tokensPerSecond: averageSpeed,
      estimatedTokensPerSecond: estimatedSpeed,
    );
  }

  /// The tokens timed over all the time written, the turn so far; null
  /// before [warmUp] of it.
  double? get averageSpeed => switch (timed) {
    (:final tokens, :final time)? => tokens / _seconds(time),
    null => null,
  };

  /// What [averageSpeed] is of.
  ({double tokens, Duration time})? get timed {
    var tokens = _sampled + _sampling * _ratio;
    var time = _written;
    if ((_first, _last) case (final first?, final last?)) {
      time += last.difference(first);
    }
    if (_told != null) {
      tokens = _toldTimed.toDouble();
      time = _toldTime;
    }
    return time < warmUp ? null : (tokens: tokens, time: time);
  }
}
