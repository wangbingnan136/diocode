import 'dart:io';

import 'package:baocode/remote/remote_binaries.dart';
import 'package:baocode/update/update_manifest.dart';
import 'package:baocode/update/version.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'all seven SSH archives use the desktop release and pass the client check',
    () async {
      final dir = Directory.systemTemp.createTempSync('diocode-servers-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final out = p.join(dir.path, 'out');
      for (final platform in DirectoryServerBinaries.platforms) {
        File(p.join(dir.path, DirectoryServerBinaries.fileName(platform)))
            .writeAsStringSync(platform);
      }
      final result = await Process.run('dart', [
        'tool/build_remote_server.dart',
        '--github-release',
        '--all',
        '--from',
        dir.path,
        '--out',
        out,
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final built = DownloadedServerBinaries.at(out, cacheDir: dir.path)!;
      expect(
        built.downloads.keys,
        unorderedEquals(DirectoryServerBinaries.platforms),
      );
      for (final entry in built.downloads.entries) {
        final file = '${DirectoryServerBinaries.fileName(entry.key)}.gz';
        expect(
          entry.value.url.toString(),
          '$releasesPage/download/v${currentAppVersion.marketing}/$file',
        );
        final bytes = File(p.join(out, file)).readAsBytesSync();
        expect(entry.value.matches(bytes), isTrue);
        expect(gzip.decode(bytes), entry.key.codeUnits);
      }
    },
  );
}
