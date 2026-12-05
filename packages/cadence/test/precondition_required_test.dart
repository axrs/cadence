import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

const incoming = RequestContract<String>(name: 'Incoming', read: readId);

/// A resource with the tag `"v1"`. The engine compares `If-Match` with the tag.
final class NoteHandler extends ResourceHandler<String, String> {
  const NoteHandler();

  @override
  Future<Lookup<String>> load(String incoming, RequestContext ctx) async => Found(incoming);

  @override
  String? etag(String resource) => '"v1"';

  @override
  Future<Reply> handleFound(String incoming, String resource, RequestContext ctx) async => const Reply.noContent();
}

Endpoint<String> endpoint(String path, Preconditions preconditions) => Endpoint<String>(
  name: 'Delete${path.hashCode}',
  method: HttpMethod.delete,
  path: path,
  incoming: incoming,
  authentication: .none,
  preconditions: preconditions,
  responses: const {},
);

Route<Object?, String> route(String path, Preconditions preconditions) => Route.of(
  endpoint(path, preconditions),
  (deps) => const NoteHandler(),
);

final app = App.build<String, String>(
  routes: [
    route('/free/:id', .none),
    route('/match/:id', .ifMatchRequired),
    route('/either/:id', .ifMatchOrUnmodifiedSinceRequired),
  ],
  root: 'root',
).valueOrNull!;

RawRequest delete(String path, [Map<String, Object> headers = const {}]) => RawRequest(
  method: HttpMethod.delete,
  uri: Uri.parse(path),
  headers: Headers.of(headers),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

Map<Object?, Object?> issueOf(RawResponse response) =>
    ((jsonDecode(utf8.decode(response.body.bytes!)) as Map)['issues'] as List).single as Map;

/// The answer of `is_precondition_required` in [trace].
Answer? answerOf(DecisionTrace trace) => [
  for (final step in trace.steps)
    if (step case NodeVisited(node: Node.isPreconditionRequired, :final answer)) answer,
].singleOrNull;

void main() {
  test('an ActionHandler with preconditions gets 500, because the engine has no tag to compare', () async {
    final actions = App.build<String, String>(
      routes: [Route.of(endpoint('/action/:id', .ifMatchRequired), (deps) => FakeHandler(deps))],
      root: 'root',
    ).valueOrNull!;
    final handled = await actions.handle(delete('/action/1', {'if-match': '"v1"'}));
    expect(handled.response.status, 500);
    expect((handled.trace.terminalNode, answerOf(handled.trace)), (Node.isPreconditionRequired, Answer.fail));
  });

  test('App.build refuses preconditions on a Route.handle route', () {
    final built = App.build<String, String>(
      routes: [
        Route.handle(
          endpoint('/function/:id', .ifMatchRequired),
          (incoming, ctx, deps) async => const Reply.noContent(),
        ),
      ],
      root: 'root',
    );
    expect(built.issuesOrNull?.first.params, containsPair('rule', 'preconditions_on_action'));
  });

  test('an endpoint with no preconditions skips the node', () async {
    final handled = await app.handle(delete('/free/1'));
    expect((handled.response.status, answerOf(handled.trace)), (204, Answer.skipped));
  });

  group('ifMatchRequired', () {
    test('a request without If-Match gets 428 at /header/if-match', () async {
      final handled = await app.handle(delete('/match/1'));
      expect(handled.response.status, 428);
      expect(issueOf(handled.response), {
        'code': 'cadence.precondition_required',
        'pointer': '/header/if-match',
        'source': 'header',
        'message': 'The If-Match header is required',
        'params': {'header': 'If-Match'},
      });
      expect((handled.trace.terminalNode, answerOf(handled.trace)), (Node.isPreconditionRequired, Answer.yes));
    });

    test('a blank If-Match is missing', () async {
      expect((await app.handle(delete('/match/1', {'if-match': '  '}))).response.status, 428);
    });

    test('If-Match passes, with any letter case of the name', () async {
      final handled = await app.handle(delete('/match/1', {'If-Match': '"v1"'}));
      expect((handled.response.status, answerOf(handled.trace)), (204, Answer.no));
    });

    test('If-Unmodified-Since is not enough', () async {
      final handled = await app.handle(delete('/match/1', {'if-unmodified-since': 'Mon, 07 Dec 2026 09:00:00 GMT'}));
      expect(handled.response.status, 428);
    });
  });

  group('ifMatchOrUnmodifiedSinceRequired', () {
    test('a request with neither header gets 428 with a hint for both', () async {
      final handled = await app.handle(delete('/either/1'));
      expect(handled.response.status, 428);
      expect(issueOf(handled.response)['hint'], {'because': 'Send If-Match or If-Unmodified-Since.'});
    });

    test('either header passes', () async {
      expect((await app.handle(delete('/either/1', {'if-match': '*'}))).response.status, 204);
      final since = await app.handle(delete('/either/1', {'if-unmodified-since': 'Mon, 07 Dec 2026 09:00:00 GMT'}));
      expect(since.response.status, 204);
    });

    test('an If-Unmodified-Since that is not an HTTP date does not meet the requirement', () async {
      final handled = await app.handle(delete('/either/1', {'if-unmodified-since': 'x'}));
      expect(handled.response.status, 428);
      expect(issueOf(handled.response)['hint'], {
        'because':
            'Send If-Match, or If-Unmodified-Since with an HTTP date, for example Sun, 06 Nov 1994 08:49:37 GMT.',
      });
    });
  });

  test('the contract runs first: a request with a bad path and no If-Match gets 422', () async {
    final strict = App.build<String, String>(
      routes: [
        Route.of(
          const Endpoint<String>(
            name: 'DeleteProduct',
            method: HttpMethod.delete,
            path: '/products/:id',
            incoming: RequestContract<String>(name: 'Strict', read: readStrict),
            authentication: .none,
            preconditions: .ifMatchRequired,
            responses: {},
          ),
          (deps) => FakeHandler(deps),
        ),
      ],
      root: 'root',
    ).valueOrNull!;
    final handled = await strict.handle(delete('/products/ord_1'));
    expect((handled.response.status, handled.trace.terminalNode), (422, Node.fromContent));
  });
}

Checked<String> readStrict(RequestReader r) {
  final id = r.path('id', const TextRule(pattern: r'^prd_', patternName: 'product_id'));
  return r.build(() => id.value);
}
