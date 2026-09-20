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
    return f.build(() => Greeting(text()));
  }

  static Object? _toData(Greeting g) => {'text': g.text};
}

Checked<String> readName(RequestReader r) {
  final name = r.path('name', const TextRule());
  return r.build(() => name());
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
      'nobody' => Reply.fail(NotFound('person', incoming)),
      'broken' => Reply.ok(Greeting.contract.of(const Greeting('Bye'))),
      _ => Reply.ok(Greeting.contract.of(Greeting('Hello, $incoming'))),
    };
  }
}

App<Object?, Object?> app({
  SystemPolicy system = const SystemPolicy(),
  ContractPolicy contracts = const ContractPolicy(),
  List<String>? lines,
}) => App.build<Object?, Object?>(
  routes: [
    Route.of(
      const Endpoint<String>(
        name: 'SayHello',
        method: HttpMethod.get,
        path: '/hello/:name',
        incoming: RequestContract<String>(name: 'IncomingSayHello', read: readName),
        authentication: Authentication.none,
        responses: {},
      ),
      (deps) => HelloHandler(),
    ),
  ],
  root: null,
  system: system,
  contracts: contracts,
  observability: Observability(logs: LogPolicy.json(write: (lines ?? []).add, summary: false)),
).valueOrNull!;

RawRequest get(String path, {String? accept}) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: accept == null ? const Headers.empty() : Headers.of({'accept': accept}),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: 'req_1', source: 'test'),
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
      expect(response.status, 200);
      expect(response.body.contentType, 'application/json');
      expect(response.headers.first('vary'), 'Accept');
      expect(bodyOf(response), {'text': 'Hello, Ada'});
      expect(HelloHandler.calls, ['Ada']);
    });

    test('the trace ends at to_content, after the ACCEPT phase and handle', () async {
      final trace = (await app().handle(get('/hello/Ada'))).trace;
      expect((trace.terminalNode, trace.status), (Node.toContent, 200));
      expect(
        [
          for (final node in [Node.hasAccept, Node.acceptMatches, Node.handle, Node.toContent]) answerOf(trace, node),
        ],
        [Answer.no, Answer.skipped, Answer.pass, Answer.pass],
      );
    });

    test('a Reject reply gives a problem with the status of its issues, and the trace ends at handle', () async {
      final handled = await app().handle(get('/hello/nobody'));
      expect(handled.response.status, 404);
      expect(handled.response.body.contentType, 'application/problem+json');
      final problem = bodyOf(handled.response);
      expect(problem['requestId'], 'req_1');
      expect([for (final issue in problem['issues']! as List) (issue as Map)['code']], ['cadence.not_found']);
      expect((handled.trace.terminalNode, answerOf(handled.trace, Node.handle)), (Node.handle, Answer.fail));
      expect(answerOf(handled.trace, Node.toContent), isNull);
    });

    test('a payload that the contract does not accept gives a 500, and to_content fails', () async {
      final handled = await app().handle(get('/hello/broken'));
      expect(handled.response.status, 500);
      expect(handled.trace.terminalNode, Node.toContent);
      expect(answerOf(handled.trace, Node.toContent), Answer.fail);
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

    test('with logAndSend, the app sends the payload and writes the violation to the log as an error', () async {
      final lines = <String>[];
      final handled = await app(
        contracts: const ContractPolicy(outgoing: OutgoingPolicy.logAndSend),
        lines: lines,
      ).handle(get('/hello/broken'));
      expect(handled.response.status, 200);
      expect(bodyOf(handled.response), {'text': 'Bye'});
      expect((handled.trace.terminalNode, answerOf(handled.trace, Node.toContent)), (Node.toContent, Answer.pass));
      expect(
        handled.trace.steps.whereType<NoteRecorded>().map((note) => (note.key, note.value)),
        [('contract.logged', 'Greeting')],
      );
      final log = jsonDecode(lines.single) as Map<String, Object?>;
      expect(log['level'], 'error');
      expect(log, containsPair('requestId', 'req_1'));
      expect(log, containsPair('endpoint', 'SayHello'));
      expect(log, containsPair('contract', 'Greeting'));
      expect(log['causes'], ['Issue(cadence.invalid_format at /body/text)']);
      expect(lines.single, isNot(contains('Bye')));
    });
  });

  group('ACCEPT', () {
    test('an Accept that a codec agrees with gives accept_matches yes', () async {
      final handled = await app().handle(get('/hello/Ada', accept: 'text/html;q=0.5, application/json'));
      expect(handled.response.status, 200);
      expect(answerOf(handled.trace, Node.hasAccept), Answer.yes);
      expect(answerOf(handled.trace, Node.acceptMatches), Answer.yes);
    });

    test('by default, an Accept that no codec agrees with gets the fallback codec, with a note', () async {
      final handled = await app().handle(get('/hello/Ada', accept: 'text/html'));
      expect(handled.response.status, 200);
      expect(handled.response.body.contentType, 'application/json');
      expect(answerOf(handled.trace, Node.acceptMatches), Answer.no);
      expect(
        handled.trace.steps.whereType<NoteRecorded>().map((note) => (note.key, note.value)),
        [('accept.fallback', 'application/json')],
      );
    });

    test('with strictAccept, an Accept that no codec agrees with gives 406, and handle does not run', () async {
      final handled = await app(
        system: const SystemPolicy(strictAccept: true),
      ).handle(get('/hello/Ada', accept: 'text/html'));
      expect(handled.response.status, 406);
      expect(handled.response.body.contentType, 'application/problem+json');
      final issue = (bodyOf(handled.response)['issues']! as List).single as Map;
      expect(issue['code'], 'cadence.not_acceptable');
      expect(handled.trace.terminalNode, Node.acceptMatches);
      expect(HelloHandler.calls, isEmpty);
    });

    test('with strictAccept, a request with no Accept header still gets an answer', () async {
      final response = await app(system: const SystemPolicy(strictAccept: true)).call(get('/hello/Ada'));
      expect(response.status, 200);
    });
  });
}
