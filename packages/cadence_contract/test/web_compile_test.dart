// The package must stay usable from Flutter web. Both web compilers must compile it.
@Tags(['web-compile'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  late Directory out;

  setUp(() => out = Directory.systemTemp.createTempSync('cadence_contract_web_'));
  tearDown(() => out.deleteSync(recursive: true));

  for (final (target, file) in [('js', 'main.js'), ('wasm', 'main.wasm')]) {
    test('cadence_contract compiles to $target', () async {
      final result = await Process.run(Platform.resolvedExecutable, [
        'compile',
        target,
        'test/web/web_entry.dart',
        '-o',
        '${out.path}/$file',
      ]);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    });
  }
}
