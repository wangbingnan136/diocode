import 'dart:async';

import '../feature_plugins.dart';
import '../l10n/l10n.dart';
import '../theme/app_theme.dart';
import '../theme/codicons.dart';
import '../workbench_pages.dart';
import '../workspace/workspace.dart';
import 'schedule_tools.dart';
import 'scheduled_tasks.dart';
import 'scheduled_tasks_view.dart';

const schedulePageId = 'schedule';

/// The scheduled tasks as one of the Plugins page's Features
/// ([FeaturePlugins]), registered where [tasks] are made (main.dart). On,
/// they run, with their page and their tools for agents; off, none of the
/// three, and the tasks stay kept.
FeaturePlugin scheduleFeature(ScheduledTasks tasks, Workspace workspace) =>
    FeaturePlugin(
      id: schedulePageId,
      icon: Codicons.clock,
      label: (context) => context.l10n.scheduleTitle,
      description: (context) => context.l10n.scheduleFeatureHint,
      start: () {
        WorkbenchPages.register(schedulePage(tasks));
        ScheduleTools.start(tasks, workspace);
        unawaited(tasks.start());
        return () {
          WorkbenchPages.unregister(schedulePageId);
          ScheduleTools.stop();
          tasks.stop();
        };
      },
    );

/// The page of [tasks] ([ScheduledTasksView]) among the window's
/// ([WorkbenchPages]).
WorkbenchPage schedulePage(ScheduledTasks tasks) => WorkbenchPage(
  id: schedulePageId,
  icon: Codicons.clock,
  label: (context) => context.l10n.scheduleTitle,
  build: (context, host) => ScheduledTasksView(
    tasks: tasks,
    workspace: host.workspace,
    onOpen: host.openAgent,
    island: AppColors.conversationSurface,
  ),
);
