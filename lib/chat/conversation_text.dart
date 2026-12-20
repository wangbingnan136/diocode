// A whole conversation as Markdown, to copy from an agent's menu: in full,
// every step with what it gave, or only what the user and the agent said.

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../workspace/workspace.dart';
import 'chat_models.dart';
import 'widgets/chat_item_view.dart' show chatItemPlainText;
import 'widgets/undo_toast.dart';

/// [items] as Markdown: each message under a heading of who wrote it, the
/// agent's words as written. With [full], its steps too (thoughts, tool
/// calls, commands, edits), each opened, in a code block.
String conversationText(
  Iterable<ChatItem> items, {
  required bool full,
  required AppLocalizations l10n,
}) {
  final parts = <String>[];
  String? speaker;
  for (final item in items) {
    final (who, text) = switch (item) {
      UserMessageItem(:final text, :final fromAgent) => (
        fromAgent ?? l10n.conversationUser,
        text,
      ),
      AssistantTextItem(:final text) => (l10n.conversationAgent, text),
      LiveStatusItem() => (null, ''),
      _ when full => (
        l10n.conversationAgent,
        chatItemPlainText(item, expanded: true, l10n: l10n),
      ),
      _ => (null, ''),
    };
    if (who == null || text.trim().isEmpty) continue;
    if (item is UserMessageItem || who != speaker) parts.add('## $who');
    speaker = who;
    parts.add(
      item is UserMessageItem || item is AssistantTextItem
          ? text.trim()
          : _fenced(text.trimRight()),
    );
  }
  return parts.join('\n\n');
}

/// [text] in a code block whose fence no backticks in it close.
String _fenced(String text) {
  final longest = RegExp('`+')
      .allMatches(text)
      .fold(0, (most, run) => math.max(most, run.end - run.start));
  final fence = '`' * math.max(3, longest + 1);
  return '$fence\n$text\n$fence';
}

/// Copies [thread]'s whole conversation ([conversationText]): opened if it
/// was not, as a click on it does, and read back to its start; then says
/// so at the window's bottom, where [context] still is.
Future<void> copyConversation(
  BuildContext context,
  AgentThread thread, {
  required bool full,
}) async {
  final l10n = context.l10n;
  final session = thread.session;
  // As session_read waits for it; a remote host's may take a while.
  for (var i = 0; i < 300 && session.loadingHistory; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  while (session.hasEarlierHistory) {
    final before = session.prependedCount;
    await session.loadEarlier();
    // A read that failed added nothing: copy what there is, not spin.
    if (session.prependedCount == before) break;
  }
  final text = conversationText(
    [for (var i = 0; i < session.itemCount; i++) session.itemAt(i)],
    full: full,
    l10n: l10n,
  );
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) {
    showUndoToast(context, l10n.turnCopied, shown: const Duration(seconds: 2));
  }
}
