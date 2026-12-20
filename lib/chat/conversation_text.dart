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
      UserMessageItem(queued: true) => (null, ''),
      UserMessageItem(:final text, :final fromAgent, :final images) => (
        fromAgent ?? l10n.conversationUser,
        [
          if (text.isNotEmpty) text,
          for (final image in images)
            if (image.number == null)
              '[${l10n.shownImage}]'
            else if (!text.contains(imageReference(image.number!)))
              imageReference(image.number!),
        ].join(' '),
      ),
      AssistantTextItem(:final text) => (l10n.conversationAgent, text),
      LiveStatusItem() => (null, ''),
      AgentItem(
        :final description,
        :final prompt,
        :final children,
        :final result,
      )
          when full =>
        (
          l10n.conversationAgent,
          [
            description,
            if (prompt != null && prompt != description) prompt,
            if (children.isNotEmpty)
              conversationText(children, full: true, l10n: l10n),
            if (result != null &&
                !children.whereType<AssistantTextItem>().any(
                  (child) => child.text == result,
                ))
              result,
          ].join('\n\n'),
        ),
      _ when full => (
        l10n.conversationAgent,
        chatItemPlainText(item, expanded: true, l10n: l10n),
      ),
      _ => (null, ''),
    };
    if (who == null || text.trim().isEmpty) continue;
    if (item is UserMessageItem || who != speaker) parts.add('## $who');
    speaker = item is UserMessageItem ? null : who;
    parts.add(
      item is UserMessageItem || item is AssistantTextItem
          ? text.trimRight()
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

// A delayed remote read must not replace a newer copy from either menu.
int _copyRequest = 0;

Future<void> copySessionId(BuildContext context, String id) async {
  if (!context.mounted) return;
  final request = ++_copyRequest;
  try {
    await Clipboard.setData(ClipboardData(text: id));
  } on Object {
    if (context.mounted && request == _copyRequest) {
      showUndoToast(
        context,
        context.l10n.copyFailed,
        shown: const Duration(seconds: 3),
      );
    }
  }
}

/// Copy only a complete conversation. A read failure or an empty selection
/// leaves the previous clipboard contents untouched.
Future<void> copyConversation(
  BuildContext context,
  AgentThread thread, {
  required bool full,
}) async {
  if (!context.mounted) return;
  final request = ++_copyRequest;
  final l10n = context.l10n;
  var message = l10n.conversationCopyFailed;
  try {
    final items = await thread.session.readConversation();
    if (request != _copyRequest) return;
    if (items != null) {
      final text = conversationText(items, full: full, l10n: l10n);
      if (text.isEmpty) {
        message = l10n.conversationCopyEmpty;
      } else {
        await Clipboard.setData(ClipboardData(text: text));
        message = l10n.turnCopied;
      }
    }
  } on Object {
    // A host or the system clipboard can be unavailable.
    message = l10n.conversationCopyFailed;
  }
  if (context.mounted && request == _copyRequest) {
    showUndoToast(context, message, shown: const Duration(seconds: 2));
  }
}
