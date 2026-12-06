import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final class Greeting {
  const Greeting(this.text);
  final String text;

  static const contract = Contract<Greeting>(name: 'Greeting', schema: ObjectRule(_read), toData: _toData);

  static Checked<Greeting> _read(ObjectReader f) {
    final text = f.required('text', const TextRule(pattern: '^Hello', patternName: 'greeting'));
    return f.build(() => Greeting(text.value));
  }

  static Object? _toData(Greeting g) => {'text': g.text};
}

Checked<String> readName(RequestReader r) {
  final name = r.path('name', const TextRule());
  return r.build(() => name.value);
}

/// Says hello to the name in the path. The name `nobody` gives `404`, and the name `broken` gives a greeting that
/// the contract does not accept.
final class HelloHandler extends ActionHandler<String> {
  /// The names of the calls of [handle], in sequence.
  static final List<String> calls = [];

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    calls.add(incoming);
    return switch (incoming) {
      'nobody' => Reply.fail(NotFound('person', id: incoming)),
      'broken' => Reply.ok(Greeting.contract.of(const Greeting('Bye'))),
      _ => Reply.ok(Greeting.contract.of(Greeting('Hello, $incoming'))),
    };
  }
}

App<Object?, Object?> app({
  SystemPolicy system = const SystemPolicy(),
  OutgoingPolicy outgoing = .fail,
  List<String>? lines,
}) => App.build<Object?, Object?>(
  routes: [
    Route.of(
      const Endpoint<String>(
        name: 'SayHello',
        method: HttpMethod.get,
        path: '/hello/:name',
        incoming: RequestContract<String>(name: 'IncomingSayHello', read: readName),
        authentication: .none,
        responses: {},
      ),
      (deps) => HelloHandler(),
    ),
  ],
  root: null,
  system: system,
  outgoing: outgoing,
  observability: Observability(logs: LogPolicy.json(write: (lines ?? []).add, summary: false)),
).valueOrNull!;

RawRequest get(String path, {String? accept}) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: accept == null ? const Headers.empty() : Headers.of({'accept': accept}),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

Map<String, Object?> bodyOf(RawResponse response) =>
    jsonDecode(utf8.decode(response.body.bytes!)) as Map<String, Object?>;

/// The answer of [node] in [trace], or `null` if the request did not visit it.
Answer? answerOf(DecisionTrace trace, Node node) => [
  for (final step in trace.steps)
    if (step case NodeVisited(node: final visited, :final answer) when visited == node) answer,
].firstOrNull;

void main() {
  setUp(HelloHandler.calls.clear);

  group('handle', () {
    test('a hello handler answers 200 with its Contracted payload, through App.call', () async {
      final response = await app().call(get('/hello/Ada'));
      expect((response.status, response.body.contentType), (200, 'application/json'));
      expect(response.headers.first('vary'), 'Accept');
      expect(bodyOf(response), {'text': 'Hello, Ada'});
    });

    test('App.call runs the handler once', () async {
      await app().call(get('/hello/Ada'));
      expect(HelloHandler.calls, ['Ada']);
    });

    test('the trace ends at to_content, after the ACCEPT phase and handle', () async {
      final trace = (await app().handle(get('/hello/Ada'))).trace;
      expect((trace.terminalNode, trace.status), (Node.toContent, 200));
      expect(
        [Node.hasAccept, Node.acceptMatches, Node.handle, Node.toContent].map((node) => answerOf(trace, node)),
        [Answer.no, Answer.skipped, Answer.pass, Answer.pass],
      );
    });

    group('a Reject reply', () {
      late Handled handled;
      setUp(() async => handled = await app().handle(get('/hello/nobody')));

      test('gives a problem with the status of its issues', () {
        expect((handled.response.status, handled.response.body.contentType), (404, 'application/problem+json'));
        final problem = bodyOf(handled.response);
        expect(problem['requestId'], 'req_1');
        expect((problem['issues']! as List).map((issue) => (issue as Map)['code']), ['cadence.not_found']);
      });

      test('ends the trace at handle', () {
        expect((handled.trace.terminalNode, answerOf(handled.trace, .handle)), (Node.handle, Answer.fail));
        expect(answerOf(handled.trace, .toContent), isNull);
      });
    });

    test('a payload that the contract does not accept gives a 500, and to_content fails', () async {
      final handled = await app().handle(get('/hello/broken'));
      expect(handled.response.status, 500);
      expect(handled.trace.terminalNode, Node.toContent);
      expect(answerOf(handled.trace, .toContent), Answer.fail);
      expect(jsonEncode(bodyOf(handled.response)), isNot(contains('Bye')));
    });
  });

  group('the outgoing contract check', () {
    test('by default, a payload that its contract refuses gives 500, and the app writes no log', () async {
      final lines = <String>[];
      final response = await app(lines: lines).call(get('/hello/broken'));
      expect(response.status, 500);
      expect(lines, isEmpty);
    });

    group('with logAndSend', () {
      late List<String> lines;
      late Handled handled;
      setUp(() async {
        lines = <String>[];
        handled = await app(outgoing: .logAndSend, lines: lines).handle(get('/hello/broken'));
      });

      test('the app sends the payload, and to_content passes', () {
        expect(handled.response.status, 200);
        expect(bodyOf(handled.response), {'text': 'Bye'});
        expect((handled.trace.terminalNode, answerOf(handled.trace, .toContent)), (Node.toContent, Answer.pass));
      });

      test('the trace has a note with the contract', () {
        expect(handled.trace.steps.whereType<NoteRecorded>().map((note) => (note.key, note.value)), [
          ('contract.logged', 'Greeting'),
        ]);
      });

      test('the app writes the violation to the log as an error of the request', () {
        final log = jsonDecode(lines.single) as Map<String, Object?>;
        expect(log['level'], 'error');
        expect(log, allOf(containsPair('requestId', 'req_1'), containsPair('endpoint', 'SayHello')));
        expect(log, containsPair('contract', 'Greeting'));
      });

      test('the log line has the causes, but not the payload', () {
        final log = jsonDecode(lines.single) as Map<String, Object?>;
        expect(log['causes'], [startsWith('Issue(cadence.invalid_format at /body/text')]);
        expect(lines.single, isNot(contains('Bye')));
      });
    });
  });

  group('ACCEPT', () {
    test('an Accept that a codec agrees with gives accept_matches yes', () async {
      final handled = await app().handle(get('/hello/Ada', accept: 'text/html;q=0.5, application/json'));
      expect(handled.response.status, 200);
      expect(answerOf(handled.trace, .hasAccept), Answer.yes);
      expect(answerOf(handled.trace, .acceptMatches), Answer.yes);
    });

    test('by default, an Accept that no codec agrees with gets the fallback codec, with a note', () async {
      final handled = await app().handle(get('/hello/Ada', accept: 'text/html'));
      expect(handled.response.status, 200);
      expect(handled.response.body.contentType, 'application/json');
      expect(answerOf(handled.trace, .acceptMatches), Answer.no);
      expect(
        handled.trace.steps.whereType<NoteRecorded>().map((note) => (note.key, note.value)),
        [('accept.fallback', 'application/json')],
      );
    });

    test('with strictAccept, an Accept that no codec agrees with gives 406 at accept_matches', () async {
      final handled = await app(
        system: const SystemPolicy(strictAccept: true),
      ).handle(get('/hello/Ada', accept: 'text/html'));
      expect((handled.response.status, handled.response.body.contentType), (406, 'application/problem+json'));
      final issue = (bodyOf(handled.response)['issues']! as List).single as Map;
      expect(issue['code'], 'cadence.not_acceptable');
      expect(handled.trace.terminalNode, Node.acceptMatches);
    });

    test('with strictAccept, an Accept that no codec agrees with does not run handle', () async {
      await app(system: const SystemPolicy(strictAccept: true)).handle(get('/hello/Ada', accept: 'text/html'));
      expect(HelloHandler.calls, isEmpty);
    });

    test('with strictAccept, a request with no Accept header still gets an answer', () async {
      final response = await app(system: const SystemPolicy(strictAccept: true)).call(get('/hello/Ada'));
      expect(response.status, 200);
    });
  });
}
