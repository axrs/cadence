import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

import 'effect_settle_test.dart' show Shop, send, workApp;

/// A logger with the [context], and the lines that it writes as maps.
(Logger, List<Map<String, Object?>>) _capture([Map<String, Object?> context = const {}]) {
  final lines = <Map<String, Object?>>[];
  final logger = Logger(write: (line) => lines.add(jsonDecode(line) as Map<String, Object?>), context: context);
  return (logger, lines);
}

/// The line that the logger of a `JobContext` writes for `reindex.page`.
final jobLine = {
  'time': isA<String>(),
  'level': 'info',
  'message': 'reindex.page',
  'requestId': 'req_7',
  'job': 'Reindex',
  'jobId': 'job_1',
  'attempt': 2,
  'page': 4,
};

void main() {
  group('the lines of an effect handler', () {
    Future<List<Map<String, Object?>>> purged() async {
      final lines = <String>[];
      await send(workApp(Shop(), logs: lines), '/purge/ok');
      return lines
          .map((line) => jsonDecode(line) as Map<String, Object?>)
          .where((line) => line['message'] == 'page.purged')
          .toList();
    }

    for (final (key, value) in [
      ('requestId', 'req_1'),
      ('method', 'GET'),
      ('path', '/purge/ok'),
      ('effect', 'Purged'),
      ('attempt', 1),
      ('page', '/a'),
    ]) {
      test('have $key', () async {
        expect((await purged()).first, containsPair(key, value));
      });
    }

    test('have one line for each effect, each with its own effectId', () async {
      final lines = await purged();
      expect(lines, hasLength(2));
      expect(lines.first['effectId'], isNot(lines.last['effectId']));
    });
  });

  test('an EffectContext adds the fields of the effect, and keeps the request id of the logger of the engine', () {
    final (logger, lines) = _capture({'requestId': 'req_7', 'method': 'POST'});
    EffectContext(
      effectId: const EffectId('eff_1'),
      type: 'ProductCreated',
      requestId: const RequestId('job_1'),
      traceId: 'trace_7',
      attempt: 3,
      recordedAt: DateTime.utc(2026, 12, 8),
      logger: logger,
    ).logger.warn('index.slow');
    expect(lines.single, allOf(containsPair('requestId', 'req_7'), containsPair('traceId', 'trace_7')));
    expect(lines.single, allOf(containsPair('effect', 'ProductCreated'), containsPair('effectId', 'eff_1')));
    expect(lines.single, containsPair('attempt', 3));
  });

  test('an EffectContext with no logger drops each line, and gives the request id of the effect', () {
    final ctx = EffectContext(
      effectId: const EffectId('eff_1'),
      type: 'T',
      requestId: const RequestId('req_1'),
      recordedAt: DateTime.utc(2026),
    );
    expect(ctx.logger.context, containsPair('requestId', 'req_1'));
    ctx.logger.info('x');
  });

  test('a JobContext adds job, jobId and attempt to the logger of the runner', () {
    final (logger, lines) = _capture({'requestId': 'req_7'});
    final now = DateTime.utc(2026, 12, 8);
    JobContext(
      jobId: const JobId('job_1'),
      name: 'Reindex',
      attempt: 2,
      enqueuedAt: now,
      deadline: now,
      effects: Effects(),
      logger: logger,
    ).logger.info('reindex.page', fields: {'page': 4});
    expect(lines.single, jobLine);
  });

  test('JobRunner.of gives the runner the outputs of the app', () {
    final lines = <String>[];
    final runner = JobRunner.of(workApp(Shop(), logs: lines));
    runner.logger.info('x');
    expect(lines, hasLength(1));
  });
}
