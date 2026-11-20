import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> readNote(ObjectReader f) {
  final title = f.required('title', const TextRule(maxLength: 200));
  return f.build(() => title.value);
}

Checked<String> readSave(RequestReader r) {
  r.path('id', const TextRule());
  final title = r.body(const ObjectRule(readNote));
  return r.build(() => title.value);
}

/// A handler that does what the title tells: `forbidden`, `unpaid`, `conflict` and `throws` stop the request at
/// their node. Each other title saves the note.
/// A note with the tag `"v1"`. The engine compares `If-Match` with the tag.
final class SaveHandler extends ResourceHandler<String, String> {
  const SaveHandler();

  @override
  Future<Lookup<String>> load(String incoming, RequestContext ctx) async => Found(incoming);

  @override
  String? etag(String resource) => '"v1"';

  @override
  Checked<void> ensureAuthorized(String incoming, RequestContext ctx) =>
      incoming == 'forbidden' ? Fail(Issues.single(const Forbidden())) : .ok;

  @override
  Checked<void> ensurePaid(String incoming, RequestContext ctx) =>
      incoming == 'unpaid' ? Fail(Issues.single(const PaymentRequired())) : .ok;

  @override
  Future<Reply> handleFound(String incoming, String resource, RequestContext ctx) async => switch (incoming) {
    'conflict' => Reply.fail(const Conflict()),
    'throws' => throw StateError('the handler failed'),
    _ => const Reply.noContent(),
  };
}

final routes = <Route<Object?, String>>[
  Route.of(
    const Endpoint<String>(
      name: 'SaveNote',
      method: HttpMethod.put,
      path: '/notes/:id',
      incoming: RequestContract<String>(name: 'IncomingSaveNote', read: readSave, body: .required),
      authentication: .required,
      preconditions: .ifMatchRequired,
      maxBodyBytes: 64,
      issues: {Forbidden.info, PaymentRequired.info, Conflict.info},
      responses: {204: ResponseSpec.empty()},
    ),
    (_) => const SaveHandler(),
  ),
];

MkApp<String> app({
  Authenticator<String>? authenticator,
  SystemPolicy system = const SystemPolicy(),
  UnitOfWork<String, String>? work,
  bool strict = true,
}) => MkApp<String>(
  routes: routes,
  dependencies: 'deps',
  authenticator: authenticator ?? MkAuthenticator.as('user_1'),
  system: system,
  work: work,
  strict: strict,
);

/// A request that passes each node, with the [title].
MkRequest save([String title = 'a note']) =>
    MkRequest(HttpMethod.put, '/notes/n1', data: {'title': title}).header('if-match', '"v1"');

/// The nodes of the REQUEST phase, in the order of the engine.
const requestNodes = [
  Node.isAuthorized,
  Node.isContentTooLarge,
  Node.isContentTypeAccepted,
  Node.fromContent,
  Node.isPreconditionRequired,
  Node.isForbidden,
  Node.isPaid,
];

/// The nodes of the ACCEPT phase, in the order of the engine.
const acceptNodes = [Node.hasAccept, Node.acceptMatches];

/// The nodes of [all] until [last], with [last].
List<Node> until(List<Node> all, Node last) => all.sublist(0, all.indexOf(last) + 1);

void main() {
  test('a request that passes each node is handled, encoded and settled', () async {
    final work = FakeUnitOfWork<String>();
    final res = await app(work: work).send(save());
    expect(res, hasStatus(204));
    expect(res.trace, haltedAt(.toContent));
    expect(res.trace, visited([...requestNodes, ...acceptNodes, .handleFound, .toContent, .settle]));
    expect(work.log, ['begin#1', 'commit#1']);
  });

  group('REQUEST', () {
    test('is_authorized: a refused credential gives 401', () async {
      final res = await app(authenticator: MkAuthenticator.refusing()).send(save());
      expect(res, hasStatus(401));
      expect(res.trace, haltedAt(.isAuthorized));
      expect(res.trace, visited([.routeMatched, .isMethodAllowed, .isAuthorized]));
    });

    test('is_content_too_large: a body larger than maxBodyBytes gives 413', () async {
      final res = await app().send(save('a title that is much too long for the limit of the body of this endpoint'));
      expect(res, hasStatus(413));
      expect(res.trace, haltedAt(.isContentTooLarge));
      expect(res.trace, visited(until(requestNodes, .isContentTooLarge)));
    });

    test('is_content_type_accepted: a body that is not JSON gives 415', () async {
      final res = await app().send(
        MkRequest(
          HttpMethod.put,
          '/notes/n1',
        ).raw('title=a'.codeUnits).header('content-type', 'text/plain').header('if-match', '"v1"'),
      );
      expect(res, hasStatus(415));
      expect(res.trace, haltedAt(.isContentTypeAccepted));
      expect(res.trace, visited(until(requestNodes, .isContentTypeAccepted)));
    });

    test('from_content: a body that does not agree with the contract gives 422', () async {
      final res = await app().send(
        MkRequest(HttpMethod.put, '/notes/n1', data: {'name': 'a note'}).header('if-match', '"v1"'),
      );
      expect(res, hasStatus(422));
      expect(res.trace, haltedAt(.fromContent));
      expect(res.trace, visited(until(requestNodes, .fromContent)));
    });

    test('is_precondition_required: no If-Match gives 428', () async {
      final res = await app().send(MkRequest(HttpMethod.put, '/notes/n1', data: {'title': 'a note'}));
      expect(res, hasStatus(428));
      expect(res.trace, haltedAt(.isPreconditionRequired));
      expect(res.trace, visited(until(requestNodes, .isPreconditionRequired)));
    });

    test('is_forbidden: ensureAuthorized gives 403', () async {
      final res = await app().send(save('forbidden'));
      expect(res, hasStatus(403));
      expect(res.trace, haltedAt(.isForbidden));
      expect(res.trace, visited(until(requestNodes, .isForbidden)));
    });

    test('is_paid: ensurePaid gives 402, after is_forbidden', () async {
      final res = await app().send(save('unpaid'));
      expect(res, hasStatus(402));
      expect(res.trace, haltedAt(.isPaid));
      expect(res.trace, visited(requestNodes));
    });
  });

  group('ACCEPT', () {
    test('has_accept: a request with no Accept goes on, and accept_matches is skipped', () async {
      final res = await app().send(save());
      expect(res, hasStatus(204));
      expect(res.trace, visited([...requestNodes, ...acceptNodes, .handleFound]));
    });

    test('accept_matches: with strictAccept, a media type that no codec makes gives 406', () async {
      final res = await app(system: const SystemPolicy(strictAccept: true)).send(save().accept('image/png'));
      expect(res, hasStatus(406));
      expect(res.trace, haltedAt(.acceptMatches));
      expect(res.trace, visited([...requestNodes, ...acceptNodes]));
    });
  });

  group('PROCESS', () {
    test('handle: a Reject of the handler gives its status', () async {
      final res = await app().send(save('conflict'));
      expect(res, hasStatus(409));
      expect(res.trace, haltedAt(.handleFound));
      expect(res.trace, visited([...requestNodes, ...acceptNodes, .handleFound]));
    });

    test('safety_net: a handler that throws gives 500', () async {
      final res = await app(strict: false).send(save('throws'));
      expect(res, hasStatus(500));
      expect(res.trace, haltedAt(.safetyNet));
      expect(res.trace, visited([...requestNodes, ...acceptNodes, .safetyNet]));
    });

    test('settle: a commit that fails gives 500', () async {
      final work = FakeUnitOfWork<String>()..failNextCommit();
      final res = await app(work: work).send(save());
      expect(res, hasStatus(500));
      expect(res.trace, haltedAt(.settle));
      expect(res.trace, visited([...requestNodes, ...acceptNodes, .handleFound, .toContent, .settle]));
      expect(work.log, ['begin#1', 'commit#1 failed']);
    });
  });
}
