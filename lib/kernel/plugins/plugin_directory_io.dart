import 'dart:io';

/// Replace an installation or the downloaded catalog. If moving the staged
/// directory fails, restore the previous copy so it remains usable offline.
Future<void> replacePluginDirectory(
  String stagedDir,
  String targetPath, {
  Future<void> Function(String from, String to)? move,
}) async {
  final target = Directory(targetPath);
  Directory? backup;
  if (await target.exists()) {
    backup = Directory(
      '$targetPath.backup-$pid-${DateTime.now().microsecondsSinceEpoch}',
    );
    await target.rename(backup.path);
  }
  try {
    if (move == null) {
      await Directory(stagedDir).rename(targetPath);
    } else {
      await move(stagedDir, targetPath);
    }
  } on Object {
    if (backup != null && await backup.exists() && !await target.exists()) {
      try {
        await backup.rename(targetPath);
      } on FileSystemException {
        // Best-effort rollback.
      }
    }
    rethrow;
  }
  if (backup != null) {
    await deleteTemporaryPluginDirectory(backup);
  }
}

Future<void> deleteTemporaryPluginDirectory(Directory dir) async {
  try {
    if (await dir.exists()) await dir.delete(recursive: true);
  } on FileSystemException {
    // Best-effort cleanup.
  }
}
