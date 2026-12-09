import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

const _getNote = Endpoint<String>.get(
  '/notes/:id',
  name: 'GetNote',
  incoming: RequestContract<String>(name: 'IncomingGetNote', read: _readId),
  authentication: .none,
  responses: {204: ResponseSpec.empty()},
);

/// Writes `note.read` at `info` and `note.cache` at `debug`.
final class _Reads extends ActionHandler<String> {
  const _Reads();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    ctx.logger
      ..info('note.read', fields: {'noteId': incoming})
      ..debug('note.cache', fields: {'hit': false});
    return const Reply.noContent();
  }
}

void main() {
  test('MkApp keeps each line as a record at each level, with the request fields', () async {
    final app = MkApp<String>(routes: [Route.of(_getNote, (_) => const _Reads())], deps: 'deps');
    await app.send(MkRequest.get('/notes/n_1'));
    expect(
      app.logs,
      contains(
        hasLog(
          level: LogLevel.info,
          message: 'note.read',
          fields: {'noteId': 'n_1', 'method': 'GET', 'path': '/notes/n_1', 'endpoint': 'GetNote'},
        ),
      ),
    );
    expect(app.logs, contains(hasLog(level: LogLevel.debug, message: 'note.cache', fields: {'hit': false})));
    expect(app.logs, contains(hasLog(message: startsWith('204 at'))));
  });

  group('a record of a warning', () {
    final logs = MkLogger(clock: () => DateTime.utc(2026, 12, 8));
    logs.logger.warn('note.slow', fields: {'ms': 900});
    final record = logs.records.single;

    test('agrees with hasLog of its level, its message and a matcher of a field', () {
      expect(record, hasLog(level: LogLevel.warn, message: 'note.slow', fields: {'ms': greaterThan(500)}));
    });

    for (final (name, matcher) in [
      ('another level', hasLog(level: LogLevel.info)),
      ('another message', hasLog(message: 'note.read')),
      ('a field with another value', hasLog(fields: {'ms': 100})),
      ('a field with no value', hasLog(fields: {'missing': null})),
    ]) {
      test('does not agree with hasLog of $name', () {
        expect(record, isNot(matcher));
      });
    }

    test('gives the time, the fields and the line', () {
      expect((record.time, record['ms']), ('2026-12-08T00:00:00.000Z', 900));
      expect('$record', record.line);
    });
  });

  test('hasLog describes what it expects and the line that it got', () {
    final logs = MkLogger();
    logs.logger.info('a');
    final description = StringDescription();
    final matcher = hasLog(level: LogLevel.error, message: 'b');
    matcher.describe(description);
    expect('$description', "a log record with level LogLevel:<LogLevel.error>, message 'b'");
    final mismatch = matcher.describeMismatch(logs.records.single, StringDescription(), {}, false).toString();
    expect(mismatch, startsWith('is the line {"time"'));
  });

  test('HandlerProbe.run gives the handler a logger, with the request id of the run', () async {
    final probe = HandlerProbe(_getNote, const _Reads());
    await probe.run('n_2');
    expect(probe.logs.records.first, hasLog(message: 'note.read', fields: {'requestId': 'run_1', 'noteId': 'n_2'}));
  });

  test('a line that is not a JSON object is a record with only the line', () {
    final record = LogRecord.parse('not json');
    expect(record.level, isNull);
    expect(record.message, '');
    expect(record.fields, isEmpty);
  });
}
