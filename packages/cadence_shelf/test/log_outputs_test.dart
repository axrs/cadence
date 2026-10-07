import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('cadence_logs_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('a file output makes the folders, and adds each line at the end of the file', () {
    final path = '${dir.path}/logs/shop.log';
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync('old line\n');
    final output = LogOutputs.file(path, format: LogFormat.logfmt).valueOrNull!;
    Logger.to([output], clock: () => DateTime.utc(2026, 12, 8))
      ..info('product.read', {'productId': 'prd_1'})
      ..debug('dropped')
      ..warn('product.slow');
    expect(File(path).readAsLinesSync(), [
      'old line',
      'time=2026-12-08T00:00:00.000Z level=info message=product.read productId=prd_1',
      'time=2026-12-08T00:00:00.000Z level=warn message=product.slow',
    ]);
    expect(output.format, LogFormat.logfmt);
    expect(output.minLevel, LogLevel.info);
  });

  test('a file that does not open gives a Fail, and does not throw', () {
    final result = LogOutputs.file(dir.path);
    expect(result, isA<Fail<LogOutput>>());
    expect((result as Fail<LogOutput>).issues.single.pointer, '/path');
  });

  test('stdout and stderr keep the format and the level', () {
    final out = LogOutputs.stdout();
    expect((out.format, out.minLevel), (LogFormat.jsonl, LogLevel.info));
    final err = LogOutputs.stderr(format: LogFormat.text, minLevel: LogLevel.warn);
    expect((err.format, err.minLevel), (LogFormat.text, LogLevel.warn));
    Logger.to([err]).info('not written');
  });
}
