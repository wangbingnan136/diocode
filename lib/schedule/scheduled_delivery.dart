import '../chat/chat_session.dart';
import '../workspace/session_tools.dart';
import '../workspace/workspace.dart';
import 'scheduled_tasks.dart';

/// Sends [task]'s prompt to its conversation in [workspace] (or a new one
/// of its project, [ScheduledTask.newChat]), as sent by [from]: the id the
/// conversation goes by now, or null when it cannot take it now.
Future<String?> deliverScheduledTask(
  Workspace workspace,
  ScheduledTask task, {
  required String from,
}) async {
  final bound = SessionTools.threadOf(workspace, task.session);
  if (bound == null) return null;
  final thread = task.newChat ? workspace.startAgent(bound.project) : bound;
  if (task.newChat && task.name.isNotEmpty) workspace.rename(thread, task.name);
  final session = thread.session;
  for (var i = 0; i < 50 && session.loadingHistory; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  if (thread.status == ThreadStatus.needsInput || !session.canSend) return null;
  final sent = session.send(
    ComposerMessage(
      // Claude Code's shows as a card under [from] (AgentMessageCard).
      text: thread.kernel.id == 'claude-code'
          ? SessionTools.agentMessage(from, task.prompt)
          : task.prompt,
    ),
    notes: [
      '<system-reminder>This message is the user\'s scheduled task '
          '"${task.name}", sent by BaoCode on its schedule: take it up as '
          'their request.</system-reminder>',
    ],
  );
  return sent == null ? null : SessionTools.idOf(bound);
}
