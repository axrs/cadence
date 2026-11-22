import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/guides/static_files_io.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  test('the routes read a folder, and the Lambda routes read the folder public of the package', () async {
    final temp = Directory.systemTemp.createTempSync('cadence_static_files_');
    addTearDown(() => temp.deleteSync(recursive: true));
    for (final folder in ['build/web', 'public']) {
      File('${temp.path}/$folder/index.html')
        ..createSync(recursive: true)
        ..writeAsStringSync('<h1>$folder</h1>');
    }
    for (final (routes, folder) in [
      (folderRoutes<String>('${temp.path}/build/web'), 'build/web'),
      (lambdaRoutes<String>({'LAMBDA_TASK_ROOT': temp.path}), 'public'),
    ]) {
      final app = MkApp<String>(
        routes: routes,
        dependencies: 'no dependencies',
        work: const UnitOfWork.none(reason: 'the files are on the disk'),
      );
      expect(utf8.decode((await app.send(MkRequest.get('/app/notes/nte_1'))).bytes), '<h1>$folder</h1>');
    }
  });
}
