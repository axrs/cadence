import 'dart:async';
import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> readMode(RequestReader r) {
  final mode = r.path('mode', const TextRule());
  return r.build(() => mode.value);
}

/// A handler that fails in the way that the path tells.
final class BrokenHandler extends ActionHandler<String> {
  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    switch (incoming) {
      case 'throws':
        throw StateError('the store is down');
      case 'lost':
        // An error of a future that the handler does not await. The handler then waits for ever.
        unawaited(Future<void>.error(ArgumentError('lost error')));
        await Completer<void>().future;
      case 'late':
        unawaited(Future<void>.delayed(const Duration(milliseconds: 5), () => throw StateError('late error')));
      case 'no-text':
        throw NoText();
      case 'split':
        return Reply.noContent(headers: Headers.of({'content-disposition': 'attachment; filename="a\r\nb.txt"'}));
      case 'latin':
        return Reply.noContent(headers: Headers.of({'content-disposition': 'attachment; filename="résumé.pdf"'}));
      case 'control':
        return Reply.noContent(headers: Headers.of({'x-note': 'a\u0001b'}));
      case 'name':
        return Reply.noContent(headers: Headers.of({'x bad': 'a'}));
      case 'encoded':
        return Reply.noContent(
          headers: Headers.of({'content-disposition': "attachment; filename*=UTF-8''r%C3%A9sum%C3%A9.pdf\t"}),
        );
    }
    return const Reply.noContent();
  }
}

/// An exception whose `toString` throws.
final class NoText implements Exception {
  @override
  String toString() => throw StateError('no text');
}

App<Object?, Object?> app(List<String> lines, {SecurityPolicy security = const SecurityPolicy.strict()}) =>
    App.build<Object?, Object?>(
      routes: [
        Route.of(
          const Endpoint<String>(
            name: 'Break',
            method: HttpMethod.get,
            path: '/break/:mode',
            incoming: RequestContract<String>(name: 'IncomingBreak', read: readMode),
            authentication: .none,
            responses: {},
          ),
          (deps) => BrokenHandler(),
        ),
      ],
      root: null,
      security: security,
      observability: Observability(logs: LogPolicy.json(write: lines.add, summary: false)),
    ).valueOrNull!;

RawRequest get(String path) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

Map<String, Object?> decode(String text) => jsonDecode(text) as Map<String, Object?>;

List<Object?> codesOf(RawResponse response) => [
  for (final issue in decode(utf8.decode(response.body.bytes!))['issues']! as List) (issue as Map)['code'],
];

void main() {
  late List<String> lines;
  setUp(() => lines = []);

  test('a response header with CR or LF gives a 500, not a split response', () async {
    final handled = await app(lines).handle(get('/break/split'));
    expect(handled.response.status, 500);
    expect(codesOf(handled.response), ['cadence.internal']);
    expect(handled.response.headers.first('content-disposition'), isNull);
    expect(lines.join(), contains('content-disposition'));
  });

  for (final (name, path) in [
    ('a value with Latin-1', '/break/latin'),
    ('a value with a control character', '/break/control'),
    ('a name that is not a token', '/break/name'),
  ]) {
    test('a header with $name gives a 500', () async {
      final handled = await app(lines).handle(get(path));
      expect(handled.response.status, 500);
      expect(codesOf(handled.response), ['cadence.internal']);
    });
  }

  test('a header with an encoded value is correct', () async {
    expect((await app(lines).handle(get('/break/encoded'))).response.status, 204);
  });

  test('a handler that throws gives a 500 that shows only cadence.internal', () async {
    final handled = await app(lines).handle(get('/break/throws'));
    expect(handled.response.status, 500);
    expect(codesOf(handled.response), ['cadence.internal']);
    expect(utf8.decode(handled.response.body.bytes!), isNot(contains('store is down')));
    expect(handled.trace.terminalNode, Node.safetyNet);
  });

  for (final (name, security) in const [
    ('with no environment', SecurityPolicy.strict()),
    ('in production', SecurityPolicy.strict(environment: .production)),
  ]) {
    test('a strict app $name shows no causes', () async {
      final handled = await app(lines, security: security).handle(get('/break/throws'));
      final issue = (decode(utf8.decode(handled.response.body.bytes!))['issues']! as List).single as Map;
      expect(issue.keys, isNot(contains('causes')));
    });
  }

  test('ProblemExposure.internal shows the internal issues as causes, but not the message of the error', () async {
    const security = SecurityPolicy.strict(problems: .internal, environment: .local);
    final handled = await app(lines, security: security).handle(get('/break/throws'));
    final issue = (decode(utf8.decode(handled.response.body.bytes!))['issues']! as List).single as Map;
    expect(issue['code'], 'cadence.internal');
    expect((issue['causes']! as List).map((cause) => (cause as Map)['code']), ['cadence.unexpected']);
    expect(utf8.decode(handled.response.body.bytes!), isNot(contains('store is down')));
  });

  test('the relaxed preset shows the causes', () async {
    const security = SecurityPolicy.relaxed(environment: .local);
    final handled = await app(lines, security: security).handle(get('/break/throws'));
    final issue = (decode(utf8.decode(handled.response.body.bytes!))['issues']! as List).single as Map;
    expect(issue['causes'], hasLength(1));
  });

  test('the trace has a SafetyNet step with the type and the hash of the stack, but not the message', () async {
    final trace = (await app(lines).handle(get('/break/throws'))).trace;
    final step = trace.steps.whereType<SafetyNet>().single;
    expect(step.errorType, 'StateError');
    expect(step.stackHash, matches(RegExp(r'^[0-9a-f]{8}$')));
    expect(step.toData(), {
      'type': 'safety_net',
      'at': step.at.inMicroseconds,
      'errorType': 'StateError',
      'stackHash': step.stackHash,
    });
  });

  test('the app writes the exception to the log as an error of the request', () async {
    await app(lines).handle(get('/break/throws'));
    final log = decode(lines.single);
    expect(log['level'], 'error');
    expect(log, containsPair('requestId', 'req_1'));
    expect(log, containsPair('handler.threw', true));
    expect(log, isNot(contains('afterResponse')));
  });

  test('the log line of the exception has the type, the message and the stack', () async {
    await app(lines).handle(get('/break/throws'));
    final log = decode(lines.single);
    expect(log, containsPair('errorType', 'StateError'));
    expect(log['error'], contains('the store is down'));
    expect(log['stackTrace'], isA<String>());
  });

  test('an error of a future that the handler does not await gives a 500, and the request ends', () async {
    final handled = await app(lines).handle(get('/break/lost'));
    expect((handled.response.status, handled.trace.terminalNode), (500, Node.safetyNet));
    expect(handled.trace.steps.whereType<SafetyNet>().single.errorType, 'ArgumentError');
    expect(decode(lines.single)['errorType'], 'ArgumentError');
  });

  test('an error after the response does not change the response, and the log tells it', () async {
    final handled = await app(lines).handle(get('/break/late'));
    expect(handled.response.status, 204);
    expect(lines, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final log = decode(lines.single);
    expect(log, containsPair('afterResponse', true));
    expect(log['error'], contains('late error'));
  });

  test('an exception whose toString throws still gives a 500 and a log line', () async {
    final handled = await app(lines).handle(get('/break/no-text'));
    expect(handled.response.status, 500);
    expect(decode(lines.single)['error'], 'a NoText that has no text');
  });

  test('the same stack gives the same hash', () {
    final one = StackTrace.fromString('#0 main (file.dart:1)');
    expect(SafetyNet.hashOf(one), SafetyNet.hashOf(StackTrace.fromString('#0 main (file.dart:1)')));
  });

  test('a different stack gives a different hash', () {
    final one = StackTrace.fromString('#0 main (file.dart:1)');
    expect(SafetyNet.hashOf(one), isNot(SafetyNet.hashOf(StackTrace.fromString('#0 main (file.dart:2)'))));
  });

  // The FNV-1a hash of an empty text is its offset basis.
  for (final (text, hash) in [('', '811c9dc5'), ('a', 'e40c292c')]) {
    test('the hash of the stack "$text" is the FNV-1a hash $hash', () {
      expect(SafetyNet.hashOf(StackTrace.fromString(text)), hash);
    });
  }
}
