import 'package:cadence/cadence.dart';
import 'package:cadence/src/http/entity_tag.dart';
import 'package:cadence/src/http/http_date.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id());
}

/// The notes that are there: `p1` with a strong tag and a time, `weak` with a weak tag, `plain` with neither.
final class PutNoteHandler extends ResourceHandler<String, String> {
  const PutNoteHandler();

  @override
  Future<Lookup<String>> load(String incoming, RequestContext ctx) async => switch (incoming) {
    'p1' || 'weak' || 'plain' => Lookup.found(incoming),
    'draft' => Lookup.missing(NotFound('note', incoming)),
    _ => const Lookup.missing(),
  };

  @override
  String? etag(String resource) => switch (resource) {
    'p1' => '"p1.3"',
    'weak' => 'W/"weak.1"',
    _ => null,
  };

  @override
  DateTime? lastModified(String resource) => resource == 'p1' ? DateTime.utc(2026, 12, 6, 9, 30, 15, 500) : null;

  @override
  Future<Reply> handleFound(String incoming, String resource, RequestContext ctx) async => const Reply.noContent();

  @override
  Future<Reply> handleMissing(String incoming, RequestContext ctx) async =>
      Reply.created(Payload.empty, location: Uri.parse('/notes/$incoming'));
}

/// The same handler for `GET`, which gives `200` with the id.
final class GetNoteHandler extends PutNoteHandler {
  const GetNoteHandler();

  @override
  Future<Reply> handleFound(String incoming, String resource, RequestContext ctx) async =>
      Reply.ok(RawPayload(EncodedBody.bytes(resource.codeUnits, contentType: 'text/plain')));
}

final app = MkApp<String>(
  routes: [
    Route.of(
      const Endpoint<String>(
        name: 'GetNote',
        method: HttpMethod.get,
        path: '/notes/:id',
        incoming: RequestContract<String>(name: 'IncomingGetNote', read: readId),
        authentication: Authentication.none,
        issues: {NotFound.info, PreconditionFailed.info},
        responses: {200: ResponseSpec.empty(), 304: ResponseSpec.empty()},
      ),
      (_) => const GetNoteHandler(),
    ),
    Route.of(
      const Endpoint<String>(
        name: 'PutNote',
        method: HttpMethod.put,
        path: '/notes/:id',
        incoming: RequestContract<String>(name: 'IncomingPutNote', read: readId),
        authentication: Authentication.none,
        preconditions: Preconditions.none,
        issues: {NotFound.info, PreconditionFailed.info},
        responses: {201: ResponseSpec.empty(), 204: ResponseSpec.empty()},
      ),
      (_) => const PutNoteHandler(),
    ),
  ],
  dependencies: 'deps',
);

/// Sends `PUT /notes/[id]` with the [headers].
Future<MkResponse> put(String id, [Map<String, String> headers = const {}]) {
  var request = MkRequest(HttpMethod.put, '/notes/$id');
  for (final MapEntry(:key, :value) in headers.entries) {
    request = request.header(key, value);
  }
  return app.send(request);
}

/// Sends `GET /notes/[id]` with the [headers].
Future<MkResponse> get(String id, [Map<String, String> headers = const {}]) {
  var request = MkRequest.get('/notes/$id');
  for (final MapEntry(:key, :value) in headers.entries) {
    request = request.header(key, value);
  }
  return app.send(request);
}

/// Matches a `304` with no body and the validators of `p1`, that halted at [node].
Matcher notModified(Node node) => allOf(
  hasStatus(304),
  hasHeader('etag', ['"p1.3"']),
  hasHeader('last-modified', [lastModified]),
  hasHeader('vary', ['Accept']),
  isA<MkResponse>().having((res) => res.trace.terminalNode, 'terminal node', node),
);

/// Matches a `412` with one `PreconditionFailed` for the [header], that halted at [node].
Matcher failed(String header, Node node) => allOf(
  hasStatus(412),
  hasProblem(
    issues: contains(hasIssue(code: 'cadence.precondition_failed', pointer: '/header/$header')),
  ),
  isA<MkResponse>().having((res) => res.trace.terminalNode, 'terminal node', node),
);

const lastModified = 'Sun, 06 Dec 2026 09:30:15 GMT';

void main() {
  group('If-Match', () {
    test('a tag that matches goes on to handleFound', () async {
      final res = await put('p1', {'if-match': '"p1.3"'});
      expect(res, hasStatus(204));
      expect(res.trace, visited([Node.missing, Node.hasIfMatch, Node.hasIfUnmodifiedSince, Node.handleFound]));
    });

    test('a list matches if one tag matches, and a comma can be in a tag', () async {
      expect(await put('p1', {'if-match': '"a,b", "p1.3"'}), hasStatus(204));
    });

    test('a tag that does not match gives 412', () async {
      expect(await put('p1', {'if-match': '"p1.2"'}), failed('if-match', Node.hasIfMatch));
    });

    test('the comparison is strong, so a weak tag never matches', () async {
      expect(await put('weak', {'if-match': 'W/"weak.1"'}), failed('if-match', Node.hasIfMatch));
    });

    test('a resource with no tag, and a value that does not parse, give 412', () async {
      expect(await put('plain', {'if-match': '"plain"'}), failed('if-match', Node.hasIfMatch));
      expect(await put('p1', {'if-match': 'p1.3'}), failed('if-match', Node.hasIfMatch));
    });

    test('* matches each resource that is there, also one with no tag', () async {
      expect(await put('plain', {'if-match': '*'}), hasStatus(204));
    });

    test('a resource that is not there fails If-Match, also *, before handleMissing', () async {
      final res = await put('new', {'if-match': '*'});
      expect(res, failed('if-match', Node.hasIfMatch));
      expect(res.trace, visited([Node.missing, Node.hasIfMatch]));
      expect(await put('new'), hasStatus(201));
    });

    test('a missing kind gives its 404, and the engine ignores If-Match (RFC 9110)', () async {
      expect(await put('draft', {'if-match': '"draft.1"'}), hasStatus(404));
    });
  });

  group('If-Unmodified-Since', () {
    test('the time of the last change, in whole seconds, passes', () async {
      final res = await put('p1', {'if-unmodified-since': lastModified});
      expect(res, hasStatus(204));
      expect(res.trace, visited([Node.hasIfMatch, Node.hasIfUnmodifiedSince, Node.handleFound]));
    });

    test('a change after the date gives 412', () async {
      expect(
        await put('p1', {'if-unmodified-since': 'Sun, 06 Dec 2026 09:30:14 GMT'}),
        failed('if-unmodified-since', Node.hasIfUnmodifiedSince),
      );
    });

    test('a date that does not parse, or a resource with no time, makes the engine ignore the header', () async {
      expect(await put('p1', {'if-unmodified-since': 'yesterday'}), hasStatus(204));
      expect(await put('plain', {'if-unmodified-since': 'Sun, 06 Dec 2026 09:30:14 GMT'}), hasStatus(204));
    });

    test('If-Match has priority, so the engine ignores If-Unmodified-Since', () async {
      final res = await put('p1', {'if-match': '"p1.3"', 'if-unmodified-since': 'Sun, 06 Dec 2026 09:30:14 GMT'});
      expect(res, hasStatus(204));
    });
  });

  group('If-None-Match', () {
    test('a GET with the current tag gives 304 with no body, and handleFound does not run', () async {
      final res = await get('p1', {'if-none-match': '"p1.3"'});
      expect(res, notModified(Node.hasIfNoneMatch));
      expect(res.response.body.bytes ?? const <int>[], isEmpty);
      expect(res.trace, visited([Node.hasIfMatch, Node.hasIfUnmodifiedSince, Node.hasIfNoneMatch]));
      expect(res.trace.steps.whereType<NodeVisited>().map((step) => step.node), isNot(contains(Node.handleFound)));
    });

    test('the comparison is weak, so a weak tag matches, and * matches each resource', () async {
      expect(await get('p1', {'if-none-match': 'W/"p1.3"'}), hasStatus(304));
      expect(await get('weak', {'if-none-match': '"weak.1"'}), hasStatus(304));
      expect(await get('plain', {'if-none-match': '*'}), hasStatus(304));
    });

    test('an other tag, a value that does not parse, or a resource with no tag give 200', () async {
      final res = await get('p1', {'if-none-match': '"p1.2", "x"'});
      expect(res, allOf(hasStatus(200), hasHeader('etag', ['"p1.3"'])));
      expect(res.trace, visited([Node.hasIfNoneMatch, Node.hasIfModifiedSince, Node.handleFound]));
      expect(await get('p1', {'if-none-match': 'p1.3'}), hasStatus(200));
      expect(await get('plain', {'if-none-match': '"plain"'}), hasStatus(200));
    });

    test('a PUT with a tag that matches gives 412', () async {
      expect(await put('p1', {'if-none-match': '"p1.3"'}), failed('if-none-match', Node.hasIfNoneMatch));
      expect(await put('p1', {'if-none-match': '*'}), failed('if-none-match', Node.hasIfNoneMatch));
    });

    test('a resource that is not there ignores If-None-Match, so a PUT can make it', () async {
      expect(await put('new', {'if-none-match': '*'}), hasStatus(201));
    });

    test('If-None-Match has priority, so the engine ignores If-Modified-Since', () async {
      final res = await get('p1', {'if-none-match': '"other"', 'if-modified-since': lastModified});
      expect(res, hasStatus(200));
    });
  });

  group('If-Modified-Since', () {
    test('no change since the date gives 304', () async {
      expect(await get('p1', {'if-modified-since': lastModified}), notModified(Node.hasIfModifiedSince));
      expect(await get('p1', {'if-modified-since': 'Mon, 07 Dec 2026 00:00:00 GMT'}), hasStatus(304));
    });

    test('a change after the date gives 200', () async {
      final res = await get('p1', {'if-modified-since': 'Sun, 06 Dec 2026 09:30:14 GMT'});
      expect(res, hasStatus(200));
      expect(res.trace, visited([Node.hasIfNoneMatch, Node.hasIfModifiedSince, Node.handleFound]));
    });

    test('a date that does not parse, a resource with no time, and a PUT make the engine ignore it', () async {
      expect(await get('p1', {'if-modified-since': 'yesterday'}), hasStatus(200));
      expect(await get('plain', {'if-modified-since': lastModified}), hasStatus(200));
      expect(await put('p1', {'if-modified-since': lastModified}), hasStatus(204));
    });
  });

  test('If-Match runs first: a failed If-Match gives 412 before If-None-Match', () async {
    final res = await get('p1', {'if-match': '"other"', 'if-none-match': '"p1.3"'});
    expect(res, failed('if-match', Node.hasIfMatch));
  });

  group('the validators of the loaded resource', () {
    test('a GET and a HEAD get them', () async {
      expect(await get('p1'), allOf(hasHeader('etag', ['"p1.3"']), hasHeader('last-modified', [lastModified])));
      final head = await app.send(MkRequest(HttpMethod.head, '/notes/p1'));
      expect(head, allOf(hasStatus(200), hasHeader('etag', ['"p1.3"']), hasHeader('last-modified', [lastModified])));
    });

    test('a PUT does not get them, because the PUT can change the resource', () async {
      final res = await put('p1', {'if-match': '"p1.3"'});
      expect(res, hasStatus(204));
      expect(res.headers.contains('etag'), isFalse);
      expect(res.headers.contains('last-modified'), isFalse);
    });
  });

  group('EntityTag', () {
    test('parses strong and weak tags, and lists', () {
      expect('${EntityTag.parse('W/"a"')}', 'W/"a"');
      expect([for (final tag in EntityTag.parseList(' "a" ,W/"b,c"')!) '$tag'], ['"a"', 'W/"b,c"']);
      expect(EntityTag.parse('a'), isNull);
      expect(EntityTag.parseList('"a" "b"'), isNull);
      expect(EntityTag.parseList('"a",'), isNull);
    });

    test('the strong comparison needs two strong tags, and the weak comparison does not', () {
      expect(const EntityTag('a').strongMatch(const EntityTag('a')), isTrue);
      expect(const EntityTag('a', weak: true).strongMatch(const EntityTag('a')), isFalse);
      expect(const EntityTag('a', weak: true).weakMatch(const EntityTag('a')), isTrue);
    });
  });

  group('parseHttpDate', () {
    final expected = DateTime.utc(1994, 11, 6, 8, 49, 37);

    test('accepts the three formats of RFC 9110', () {
      expect(parseHttpDate('Sun, 06 Nov 1994 08:49:37 GMT'), expected);
      expect(parseHttpDate('Sunday, 06-Nov-94 08:49:37 GMT', now: DateTime.utc(2026)), expected);
      expect(parseHttpDate('Sun Nov  6 08:49:37 1994'), expected);
    });

    test('gives null for other text and for dates that do not exist', () {
      expect(parseHttpDate('2026-12-06T09:30:15Z'), isNull);
      expect(parseHttpDate('Sat, 31 Feb 2026 00:00:00 GMT'), isNull);
      expect(parseHttpDate('Sun, 06 Foo 1994 08:49:37 GMT'), isNull);
    });

    test('formatHttpDate and parseHttpDate agree', () {
      expect(parseHttpDate(formatHttpDate(DateTime.utc(2026, 12, 6, 9, 30, 15))), DateTime.utc(2026, 12, 6, 9, 30, 15));
    });
  });
}
