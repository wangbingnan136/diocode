import 'dart:io';

import 'package:path/path.dart' as p;

import '../workspace/preference_store.dart';
import '../workspace/preference_store_io.dart';

String? schedulePath(PreferenceStore store) {
  if (store is! FilePreferenceStore || store.path == null) return null;
  return p.normalize(p.absolute(store.path!));
}

// File locks on Unix can be shared by handles in the same process. Queue
// callers in the same isolate as well as locking out other app processes.
final _queues = <String, Future<void>>{};

Future<T> withScheduleLock<T>(String path, Future<T> Function() action) {
  final previous = _queues[path] ?? Future<void>.value();
  final result = previous.then((_) async {
    // The JSON is replaced atomically, so lock a separate, stable file.
    final lock = File('$path.lock');
    await lock.parent.create(recursive: true);
    final handle = await lock.open(mode: FileMode.append);
    try {
      await handle.lock(FileLock.blockingExclusive);
      return await action();
    } finally {
      await handle.close();
    }
  });
  final tail = result.then<void>((_) {}, onError: (Object _) {});
  _queues[path] = tail;
  tail.then((_) {
    if (identical(_queues[path], tail)) _queues.remove(path);
  });
  return result;
}
