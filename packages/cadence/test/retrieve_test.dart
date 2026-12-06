import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// A handler that finds what the id tells. `p1` and `secret` are there.
final class NoteHandler extends ResourceHandler<String, String> {
  const NoteHandler();

  @override
  Future<Lookup<String>> load(String incoming, RequestContext ctx) async => switch (incoming) {
    'p1' || 'secret' || 'conflict' || 'renamed' => Lookup.found('note $incoming'),
    'draft' => Lookup.missing(kind: NotFound('note', id: incoming)),
    'old' => Lookup.gone(kind: Gone('note', id: incoming)),
    'old-default' => const Lookup.gone(),
    'moved' => Lookup.moved(Uri.parse('/notes/p1'), permanent: true),
    'moved-308' => Lookup.moved(Uri.parse('/notes/p1'), permanent: true, preserveMethod: true),
    'temp' => Lookup.moved(Uri.parse('/notes/p1')),
    'temp-307' => Lookup.moved(Uri.parse('/notes/p1'), preserveMethod: true),
    'broken' => Lookup.failed(Issues.single(const Unavailable())),
    _ => const Lookup.missing(),
  };

  @override
  Checked<void> ensureAuthorizedFor(String incoming, String resource, RequestContext ctx) =>
      resource == 'note secret' ? Fail(Issues.single(NotFound('note', id: incoming))) : .ok;

  @override
  String? etag(String resource) => '"${resource.substring(5)}.3"';

  @override
  DateTime? lastModified(String resource) => DateTime.utc(2026, 12, 6, 9, 30, 15, 500);

  @override
  Future<Reply> handleFound(String incoming, String resource, RequestContext ctx) async => switch (incoming) {
    'conflict' => Reply.fail(const Conflict()),
    'renamed' => Reply.noContent(headers: const Headers.empty().add('etag', '"renamed.4"')),
    _ => const Reply.noContent(),
  };
}

/// A handler for `PUT` that makes a note that is not there.
final class PutNoteHandler extends ResourceHandler<String, String> {
  const PutNoteHandler();

  @override
  Future<Lookup<String>> load(String incoming, RequestContext ctx) async =>
      incoming == 'p1' ? const Lookup.found('note p1') : const Lookup.missing();

  @override
  Future<Reply> handleFound(String incoming, String resource, RequestContext ctx) async => const Reply.noContent();

  @override
  Future<Reply> handleMissing(String incoming, RequestContext ctx) async =>
      Reply.created(Payload.empty, location: Uri.parse('/notes/$incoming'));
}

const redirects = {
  301: ResponseSpec.empty(),
  302: ResponseSpec.empty(),
  307: ResponseSpec.empty(),
  308: ResponseSpec.empty(),
};

final routes = <Route<Object?, String>>[
  Route.of(
    const Endpoint<String>(
      name: 'GetNote',
      method: HttpMethod.get,
      path: '/notes/:id',
      incoming: RequestContract<String>(name: 'IncomingGetNote', read: readId),
      authentication: .none,
      issues: {NotFound.info, Gone.info, Conflict.info},
      responses: {204: ResponseSpec.empty(), ...redirects},
    ),
    (_) => const NoteHandler(),
  ),
  Route.of(
    const Endpoint<String>(
      name: 'PutNote',
      method: HttpMethod.put,
      path: '/notes/:id',
      incoming: RequestContract<String>(name: 'IncomingPutNote', read: readId),
      authentication: .none,
      issues: {NotFound.info},
      responses: {201: ResponseSpec.empty(), 204: ResponseSpec.empty()},
    ),
    (_) => const PutNoteHandler(),
  ),
];

final app = MkApp<String>(routes: routes, deps: 'deps');

Future<MkResponse> get(String id) => app.send(MkRequest.get('/notes/$id'));

/// The nodes until the RETRIEVE phase, in the order of the engine.
const beforeRetrieve = [Node.isPaid, Node.hasAccept, Node.acceptMatches];

void main() {
  test('found: the handler gets the resource in handleFound', () async {
    final res = await get('p1');
    expect(res, hasStatus(204));
    expect(res.trace, haltedAt(.toContent));
    expect(res.trace, visited([...beforeRetrieve, .missing, .handleFound, .toContent]));
  });

  test('found: a Reject of handleFound halts at handle_found', () async {
    final res = await get('conflict');
    expect(res, hasStatus(409));
    expect(res.trace, haltedAt(.handleFound));
  });

  test('found: ensureAuthorizedFor can hide the resource with 404', () async {
    final res = await get('secret');
    expect(res, allOf(hasStatus(404), hasProblem(issues: contains(hasIssue(code: 'cadence.not_found')))));
    expect(res.trace, haltedAt(.isForbidden));
    expect(res.trace, visited([...beforeRetrieve, .missing, .isForbidden]));
  });

  group('missing', () {
    test('a kind gives 404 with the kind, and handleMissing is not called', () async {
      final res = await get('draft');
      expect(res, hasStatus(404));
      expect(
        res,
        hasProblem(
          issues: contains(hasIssue(code: 'cadence.not_found', params: containsPair('id', 'draft'))),
        ),
      );
      expect(res.trace, haltedAt(.missing));
    });

    test('no kind calls handleMissing, which gives 404 by default', () async {
      final res = await get('nothing');
      expect(res, hasStatus(404));
      expect(res.trace, haltedAt(.handleMissing));
      expect(res.trace, visited([...beforeRetrieve, .missing, .handleMissing]));
    });

    test('a PUT can make the resource in handleMissing', () async {
      final res = await app.send(MkRequest(HttpMethod.put, '/notes/new'));
      expect(res, allOf(hasStatus(201), hasHeader('location', ['/notes/new'])));
      expect(res.trace, visited([.missing, .handleMissing, .toContent]));
    });
  });

  group('moved', () {
    test('a permanent move gives 301, and 308 if the method stays', () async {
      final res = await get('moved');
      expect(res, allOf(hasStatus(301), hasHeader('location', ['/notes/p1'])));
      expect(res.trace, haltedAt(.movedPermanently));
      expect((await get('moved-308')).status, 308);
    });

    test('a temporary move gives 302, and 307 if the method stays', () async {
      final res = await get('temp');
      expect(res, allOf(hasStatus(302), hasHeader('location', ['/notes/p1'])));
      expect(res.trace, haltedAt(.movedTemporarily));
      expect((await get('temp-307')).status, 307);
    });
  });

  test('gone: 410 with the kind of the handler', () async {
    final res = await get('old');
    expect(res, hasStatus(410));
    expect(
      res,
      hasProblem(
        issues: contains(hasIssue(code: 'cadence.gone', params: containsPair('id', 'old'))),
      ),
    );
  });

  test('gone: the trace ends at gone_permanently, after missing', () async {
    final res = await get('old');
    expect(res.trace, haltedAt(.gonePermanently));
    expect(res.trace, visited([...beforeRetrieve, .missing, .gonePermanently]));
  });

  test('gone: 410 with Gone(resource) by default', () async {
    expect((await get('old-default')).status, 410);
  });

  test('failed: the status comes from the issues', () async {
    final res = await get('broken');
    expect(res, hasStatus(503));
    expect(res.trace, haltedAt(.missing));
  });

  group('validators', () {
    test('a success of handleFound has the ETag and the Last-Modified of the resource', () async {
      final res = await get('p1');
      expect(res, hasHeader('etag', ['"p1.3"']));
      expect(res, hasHeader('last-modified', ['Sun, 06 Dec 2026 09:30:15 GMT']));
    });

    test('an ETag of the reply replaces the ETag of the resource', () async {
      expect(await get('renamed'), hasHeader('etag', ['"renamed.4"']));
    });

    for (final (name, id) in [
      ('a failure', 'conflict'),
      ('a draft', 'draft'),
      ('a missing resource', 'nothing'),
      ('a move', 'moved'),
    ]) {
      test('$name has no validators', () async {
        final res = await get(id);
        expect((res.headers.contains('etag'), res.headers.contains('last-modified')), (false, false));
      });
    }

    test('formatHttpDate gives the IMF-fixdate of RFC 9110 in UTC, with no fractions', () {
      expect(formatHttpDate(DateTime.utc(1994, 11, 6, 8, 49, 37)), 'Sun, 06 Nov 1994 08:49:37 GMT');
      expect(formatHttpDate(DateTime.utc(2026, 1, 1, 0, 0, 0, 999)), 'Thu, 01 Jan 2026 00:00:00 GMT');
      expect(formatHttpDate(DateTime.utc(2026, 7, 1, 12).toLocal()), 'Wed, 01 Jul 2026 12:00:00 GMT');
    });
  });
}
