import '../workspace/preference_store.dart';

String? schedulePath(PreferenceStore store) => null;

Future<T> withScheduleLock<T>(String path, Future<T> Function() action) =>
    action();
