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
  final rec = TraceRecorder(
    requestId: const RequestId('req_1'),
    traceId: 'trace_1',
    startedAt: _time,
    clock: () => took,
  )..visit(node, .fail);
  return rec.finish(status: status, terminalNode: node, endpoint: 'GetProduct', routeTemplate: '/products/{id}');
}

/// Fields with values that text and logfmt must put in quotes, a list, `null` and a `bool`.
const quotedFields = <String, Object?>{
  'q': 'x=1',
  'quote': 'say "hi"',
  'empty': '',
  'list': [1, 'two'],
  'none': null,
  'ok': true,
};

void main() {
  group('Logger', () {
    test('writes one JSON object on one line, with the keys in a fixed sequence', () {
      final (logger, lines) = capture(context: {'requestId': 'req_1'});
      logger.info('hello', fields: {'count': 2});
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
      logger.child({'traceId': 'trace_1', 'endpoint': 'B'}).info('x', fields: {'endpoint': 'C', 'level': 'z', 'n': 1});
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

    for (final (key, value, json) in [
      ('at', DataTimestamp(_time), '2026-12-07T09:30:00.000Z'),
      ('bytes', DataBytes([1, 2, 3]), 'AQID'),
      ('amount', DataDecimal.parse('19.90').valueOrNull, '19.90'),
      ('small', BigInt.from(42), 42),
      ('big', BigInt.two.pow(64), '18446744073709551616'),
      ('nan', double.nan, 'NaN'),
    ]) {
      test('writes the value of $key as the JSON value $json', () {
        final (logger, lines) = capture();
        logger.info('x', fields: {key: value});
        expect(decode(lines.single), containsPair(key, json));
      });
    }

    test('writes the Data wrappers in a list as JSON values', () {
      final (logger, lines) = capture();
      logger.info(
        'x',
        fields: {
          'nested': [
            {'at': DataTimestamp(_time)},
          ],
        },
      );
      expect(decode(lines.single)['nested'], [
        {'at': '2026-12-07T09:30:00.000Z'},
      ]);
    });

    test('a value that is not Data shows as its debug form and does not throw', () {
      final (logger, lines) = capture();
      logger.info('x', fields: {'error': StateError('bad')});
      expect(decode(lines.single)['error'], '<not data: StateError>');
    });
  });

  group('RequestSummary', () {
    test('gives the facts of the request', () {
      final summary = RequestSummary.of(trace(403, .isForbidden));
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

    LogLevel levelOf(int status, {bool logBadRequests = false}) =>
        RequestSummary.of(trace(status, .toContent)).level(logBadRequests: logBadRequests);

    for (final (statuses, level) in [
      ([200, 204, 304, 400, 401, 403, 409, 422], LogLevel.info),
      ([402, 404, 406, 410, 412, 413, 415, 428, 429], LogLevel.warn),
      ([500, 504], LogLevel.error),
    ]) {
      for (final status in statuses) {
        test('the level of $status is ${level.name}', () {
          expect(levelOf(status), level);
        });
      }
    }

    test('the level of 400 is warn if the app logs the bad requests', () {
      expect(levelOf(400, logBadRequests: true), LogLevel.warn);
    });

    test('writes one line without the trace for a status below 500', () {
      final (logger, lines) = capture();
      RequestSummary.of(trace(200, .toContent)).writeTo(logger);
      final record = decode(lines.single);
      expect(record, containsPair('message', '200 at to_content'));
      expect(record, containsPair('level', 'info'));
      expect(record, isNot(contains('trace')));
    });

    test('writes the full trace with a 5xx status', () {
      final (logger, lines) = capture();
      RequestSummary.of(trace(500, .safetyNet)).writeTo(logger);
      final record = decode(lines.single);
      expect(record, containsPair('level', 'error'));
      expect((record['trace']! as Map<String, Object?>)['startedAt'], '2026-12-07T09:30:00.000Z');
      expect((record['trace']! as Map<String, Object?>)['steps'], hasLength(1));
    });
  });

  group('LogFormat and LogOutput', () {
    /// A logger with one output in each format at the level trace, and the lines of each output.
    (Logger, Map<LogFormat, List<String>>) formats() {
      final lines = {for (final format in LogFormat.values) format: <String>[]};
      final logger = Logger.to(
        [
          for (final format in LogFormat.values) LogOutput(write: lines[format]!.add, format: format, minLevel: .trace),
        ],
        context: {'requestId': 'req_7', 'traceId': 'trace_7', 'method': 'GET', 'path': '/products/prd_1'},
        clock: () => DateTime.utc(2026, 12, 8, 10, 15, 0, 123),
      );
      return (logger, lines);
    }

    test('the same record in each format', () {
      final (logger, lines) = formats();
      logger.info('product.read', fields: {'productId': 'prd_1'});
      expect(
        lines[LogFormat.jsonl]!.single,
        '{"time":"2026-12-08T10:15:00.123Z","level":"info","message":"product.read","requestId":"req_7",'
        '"traceId":"trace_7","method":"GET","path":"/products/prd_1","productId":"prd_1"}',
      );
      expect(
        lines[LogFormat.text]!.single,
        '2026-12-08T10:15:00.123Z INFO  req_7 GET /products/prd_1 product.read productId=prd_1',
      );
      expect(
        lines[LogFormat.logfmt]!.single,
        'time=2026-12-08T10:15:00.123Z level=info message=product.read requestId=req_7 traceId=trace_7 method=GET '
        'path=/products/prd_1 productId=prd_1',
      );
    });

    group('a value with a space, =, a quote or a backslash, and a list', () {
      const pairs = r'q="x=1" quote="say \"hi\"" empty="" list="[1,\"two\"]" none=null ok=true';
      late Map<LogFormat, List<String>> lines;
      setUp(() {
        final (logger, written) = formats();
        logger.warn('a b', fields: quotedFields);
        lines = written;
      });

      test('are in quotes in text, and the list is JSON', () {
        expect(lines[LogFormat.text]!.single, '2026-12-08T10:15:00.123Z WARN  req_7 GET /products/prd_1 a b $pairs');
      });

      test('are in quotes in logfmt, and the list is JSON', () {
        expect(
          lines[LogFormat.logfmt]!.single,
          endsWith('message="a b" requestId=req_7 traceId=trace_7 method=GET path=/products/prd_1 $pairs'),
        );
      });
    });

    test('each output writes only the levels at its minimum or higher, and a writer that throws stops only its '
        'output', () {
      final collector = <String>[];
      final person = <String>[];
      Logger.to([
          LogOutput(write: collector.add),
          LogOutput(write: person.add, format: .text, minLevel: .warn),
          LogOutput(write: (_) => throw StateError('the disk is full'), minLevel: .trace),
        ], clock: () => _time)
        ..debug('a')
        ..info('b')
        ..error('c');
      expect(collector.map((line) => decode(line)['message']), ['b', 'c']);
      expect(person, ['2026-12-07T09:30:00.000Z ERROR c']);
    });

    for (final format in LogFormat.values) {
      test('the redaction applies before the output ${format.name} gets the record: each text is bounded', () {
        final (logger, lines) = formats();
        logger.info('long', fields: {'note': 'a' * 300});
        expect(lines[format]!.single, contains('(300 characters)'));
        expect(lines[format]!.single, isNot(contains('a' * 257)));
      });
    }
  });

  group('Observability', () {
    for (final (name, policy) in [
      ('Observability.stdout', const Observability.stdout().logs),
      ('Observability', const Observability().logs),
      ('LogPolicy', const LogPolicy()),
    ]) {
      test('$name writes JSON logs with print, at the level info and higher', () {
        final output = policy.outputs.single;
        expect(output.write, same(print));
        expect((output.format, output.minLevel), (LogFormat.jsonl, LogLevel.info));
      });
    }

    test('a log policy gives a logger with its writer and the context', () {
      final lines = <String>[];
      LogPolicy.json(write: lines.add).logger(context: {'requestId': 'r'}, clock: () => _time).info('x');
      expect(decode(lines.single), containsPair('requestId', 'r'));
    });
  });
}
