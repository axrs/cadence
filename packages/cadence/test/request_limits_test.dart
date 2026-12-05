import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

final routes = [
  Route.of(
    const Endpoint<String>(
      name: 'CreateNote',
      method: HttpMethod.post,
      path: '/notes',
      incoming: RequestContract<String>(name: 'IncomingCreateNote', read: readNothing, body: .required),
      authentication: .none,
      idempotency: Idempotency.notApplicable(reason: 'test'),
      responses: {},
    ),
    (String deps) => const FakeHandler<String>(),
  ),
  Route.of(
    const Endpoint<String>(
      name: 'ListNotes',
      method: HttpMethod.get,
      path: '/notes',
      incoming: RequestContract<String>(name: 'IncomingListNotes', read: readNothing),
      authentication: .none,
      responses: {},
    ),
    (String deps) => const FakeHandler<String>(),
  ),
];

App<String, String> app(RequestLimits limits) => App.build<String, String>(
  routes: routes,
  root: 'root',
  security: SecurityPolicy.strict(limits: limits),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

RawRequest request(HttpMethod method, String uri, {Object? json}) => RawRequest(
  method: method,
  uri: Uri.parse(uri),
  headers: json == null ? const Headers.empty() : Headers.of({'content-type': 'application/json'}),
  body: json == null ? RequestBody.empty() : RequestBody.bytes(utf8.encode(jsonEncode(json))),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

Map<Object?, Object?> issueOf(RawResponse response) =>
    ((jsonDecode(utf8.decode(response.body.bytes!)) as Map)['issues'] as List).single as Map;

/// A JSON value with [levels] levels of lists, for example `[[1]]` for two levels.
Object? nested(int levels) {
  Object? value = 1;
  for (var i = 0; i < levels; i++) {
    value = [value];
  }
  return value;
}

void main() {
  group('the depth of the body', () {
    final limited = app(const RequestLimits.standard(depth: 3));

    test('a body at the limit passes', () async {
      final handled = await limited.handle(request(HttpMethod.post, '/notes', json: nested(3)));
      expect(handled.response.status, 204);
    });

    test('a body deeper than the limit gives 400 with cadence.too_deep', () async {
      final handled = await limited.handle(request(HttpMethod.post, '/notes', json: {'a': nested(3)}));
      expect(handled.response.status, 400);
      expect(issueOf(handled.response), containsPair('code', 'cadence.too_deep'));
      expect(issueOf(handled.response), containsPair('source', 'body'));
    });

    test('a very deep body does not overflow the stack', () async {
      final deep = '${'[' * 100000}${']' * 100000}';
      final raw = RawRequest(
        method: HttpMethod.post,
        uri: Uri.parse('/notes'),
        headers: Headers.of({'content-type': 'application/json'}),
        body: RequestBody.bytes(utf8.encode(deep)),
        meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
      );
      final handled = await app(const RequestLimits.standard(bodyBytes: 1 << 20)).handle(raw);
      expect(handled.response.status, 400);
    });
  });

  group('the number of query parameters', () {
    final limited = app(const RequestLimits.standard(queryParameters: 3));

    test('a query at the limit passes, and each value of a repeated name counts', () async {
      final handled = await limited.handle(request(HttpMethod.get, '/notes?a=1&a=2&b=3'));
      expect(handled.response.status, 204);
    });

    test('a query over the limit gives 422 with cadence.too_large on the query', () async {
      final handled = await limited.handle(request(HttpMethod.get, '/notes?a=1&a=2&b=3&c=4'));
      expect(handled.response.status, 422);
      final issue = issueOf(handled.response);
      expect(issue, containsPair('code', 'cadence.too_large'));
      expect(issue, containsPair('source', 'query'));
    });
  });

  group('a query whose escapes do not decode', () {
    final standard = app(const RequestLimits.standard());

    for (final target in ['/notes?limit=%FF', '/notes?limit=%E0%A4', '/notes?%FF=1']) {
      test('$target gives 400 with cadence.malformed on the query', () async {
        final handled = await standard.handle(request(HttpMethod.get, target));
        expect(handled.response.status, 400);
        final issue = issueOf(handled.response);
        expect(issue, containsPair('code', 'cadence.malformed'));
        expect(issue, containsPair('source', 'query'));
      });
    }

    test('decodeQuery gives the values, or a Fail that does not throw', () {
      expect(decodeQuery(Uri.parse('/notes?a=1&a=%C3%A9')).valueOrNull, {
        'a': ['1', 'é'],
      });
      expect(decodeQuery(Uri.parse('/notes?a=%FF')), isA<Fail<Map<String, List<String>>>>());
    });

    test('a version in a query that does not decode is not read', () {
      expect(const VersionSource.query('v').read(request(HttpMethod.get, '/notes?v=%FF')), isNull);
      expect(const VersionSource.query('v').read(request(HttpMethod.get, '/notes?v=1&v=2')), '2');
    });
  });

  test('the limits of the contracts come from RequestLimits', () {
    final built = app(const RequestLimits.standard(keysPerObject: 5, itemsPerList: 6, issues: 7));
    final contracts = built.contracts;
    expect((contracts.maxKeysPerObject, contracts.maxItemsPerList, contracts.maxIssues), (5, 6, 7));
    expect(contracts.outgoing, OutgoingPolicy.fail);
  });

  test('the standard limits', () {
    const limits = RequestLimits.standard();
    expect(
      (limits.uriLength, limits.headerBytes, limits.bodyBytes, limits.queryParameters),
      (8 * 1024, 16 * 1024, 1024 * 1024, 100),
    );
    expect((limits.depth, limits.keysPerObject, limits.itemsPerList, limits.issues), (32, 256, 10000, 100));
  });
}
