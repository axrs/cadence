import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final _time = DateTime.utc(2026, 12, 7, 9, 30);

/// Returns a logger and the list of the lines that it writes.
(Logger, List<String>) capture({Map<String, Object?> context = const {}}) {
  final lines = <String>[];
  return (Logger(write: lines.add, context: context, clock: () => _time), lines);
}

Map<String, Object?> decode(String line) => jsonDecode(line) as Map<String, Object?>;

DecisionTrace trace(int status, Node node, {Duration took = const Duration(microseconds: 12345)}) {
  final rec = TraceRecorder(requestId: 'req_1', traceId: 'trace_1', startedAt: _time, clock: () => took)
    ..visit(node, Answer.fail);
  return rec.finish(status: status, terminalNode: node, endpoint: 'GetProduct', routeTemplate: '/products/{id}');
}

void main() {
  group('Logger', () {
    test('writes one JSON object on one line, with the keys in a fixed sequence', () {
      final (logger, lines) = capture(context: {'requestId': 'req_1'});
      logger.info('hello', {'count': 2});
      expect(
        lines.single,
        '{"time":"2026-12-07T09:30:00.000Z","level":"info","message":"hello","requestId":"req_1","count":2}',
      );
    });

    test('each method writes its level: the six levels of OpenTelemetry', () {
      final (logger, lines) = capture();
      logger
        ..trace('a')
        ..debug('b')
        ..info('c')
        ..warn('d')
        ..error('e')
        ..fatal('f');
      expect(lines.map((l) => decode(l)['level']), ['trace', 'debug', 'info', 'warn', 'error', 'fatal']);
      expect(LogLevel.values.map((level) => level.name), ['trace', 'debug', 'info', 'warn', 'error', 'fatal']);
    });

    test('a child replaces a context value, and a field cannot replace one: it goes in as fields.<name>', () {
      final (logger, lines) = capture(context: {'requestId': 'req_1', 'endpoint': 'A'});
      logger.child({'traceId': 'trace_1', 'endpoint': 'B'}).info('x', {'endpoint': 'C', 'level': 'z', 'n': 1});
      expect(decode(lines.single), {
        'time': '2026-12-07T09:30:00.000Z',
        'level': 'info',
        'message': 'x',
        'requestId': 'req_1',
        'endpoint': 'B',
        'traceId': 'trace_1',
        'fields.endpoint': 'C',
        'fields.level': 'z',
        'n': 1,
      });
      expect(logger.context, {'requestId': 'req_1', 'endpoint': 'A'});
    });

    test('the time is UTC with milliseconds, and a writer that throws does not stop the caller', () {
      final lines = <String>[];
      Logger(write: lines.add, clock: () => DateTime.utc(2026, 12, 8, 10, 15, 0, 123, 456)).info('x');
      expect(decode(lines.single)['time'], '2026-12-08T10:15:00.123Z');
      Logger(write: (_) => throw StateError('the disk is full')).error('x');
      Logger.none().fatal('x');
    });

    test('writes the Data wrappers as JSON values', () {
      final (logger, lines) = capture();
      logger.info('x', {
        'at': DataTimestamp(_time),
        'bytes': DataBytes([1, 2, 3]),
        'amount': DataDecimal.parse('19.90').valueOrNull,
        'small': BigInt.from(42),
        'big': BigInt.two.pow(64),
        'nan': double.nan,
        'nested': [
          {'at': DataTimestamp(_time)},
        ],
      });
      expect(decode(lines.single), containsPair('at', '2026-12-07T09:30:00.000Z'));
      expect(decode(lines.single), containsPair('bytes', 'AQID'));
      expect(decode(lines.single), containsPair('amount', '19.90'));
      expect(decode(lines.single), containsPair('small', 42));
      expect(decode(lines.single), containsPair('big', '18446744073709551616'));
      expect(decode(lines.single), containsPair('nan', 'NaN'));
      expect(decode(lines.single)['nested'], [
        {'at': '2026-12-07T09:30:00.000Z'},
      ]);
    });

    test('a value that is not Data shows as its debug form and does not throw', () {
      final (logger, lines) = capture();
      logger.info('x', {'error': StateError('bad')});
      expect(decode(lines.single)['error'], '<not data: StateError>');
    });
  });

  group('RequestSummary', () {
    test('gives the facts of the request', () {
      final summary = RequestSummary.of(trace(403, Node.isForbidden));
      expect(summary.message, '403 at is_forbidden');
      expect(summary.toData(), {
        'requestId': 'req_1',
        'traceId': 'trace_1',
        'endpoint': 'GetProduct',
        'routeTemplate': '/products/{id}',
        'status': 403,
        'terminalNode': 'is_forbidden',
        'durationMs': 12.345,
      });
    });

    test('the level depends on the status', () {
      LogLevel levelOf(int status, {bool logBadRequests = false}) =>
          RequestSummary.of(trace(status, Node.toContent)).level(logBadRequests: logBadRequests);
      for (final status in [200, 204, 304, 400, 401, 403, 409, 422]) {
        expect(levelOf(status), LogLevel.info, reason: '$status');
      }
      for (final status in [402, 404, 406, 410, 412, 413, 415, 428, 429]) {
        expect(levelOf(status), LogLevel.warn, reason: '$status');
      }
      expect(levelOf(400, logBadRequests: true), LogLevel.warn);
      expect(levelOf(500), LogLevel.error);
      expect(levelOf(504), LogLevel.error);
    });

    test('writes one line without the trace for a status below 500', () {
      final (logger, lines) = capture();
      RequestSummary.of(trace(200, Node.toContent)).writeTo(logger);
      final record = decode(lines.single);
      expect(record, containsPair('message', '200 at to_content'));
      expect(record, containsPair('level', 'info'));
      expect(record, isNot(contains('trace')));
    });

    test('writes the full trace with a 5xx status', () {
      final (logger, lines) = capture();
      RequestSummary.of(trace(500, Node.safetyNet)).writeTo(logger);
      final record = decode(lines.single);
      expect(record, containsPair('level', 'error'));
      expect((record['trace']! as Map<String, Object?>)['startedAt'], '2026-12-07T09:30:00.000Z');
      expect((record['trace']! as Map<String, Object?>)['steps'], hasLength(1));
    });
  });

  group('Observability', () {
    test('stdout writes JSON logs with print', () {
      const observability = Observability.stdout();
      expect(observability.logs.write, same(print));
      expect(const Observability().logs.write, same(print));
    });

    test('a log policy gives a logger with its writer and the context', () {
      final lines = <String>[];
      LogPolicy.json(write: lines.add).logger(context: {'requestId': 'r'}, clock: () => _time).info('x');
      expect(decode(lines.single), containsPair('requestId', 'r'));
    });
  });
}
