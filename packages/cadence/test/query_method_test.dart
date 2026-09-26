import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// Reads the text `q` from the body.
Checked<String> readSearch(RequestReader r) {
  final body = r.body(const ObjectRule(_readQ));
  return r.build(() => body());
}

Checked<String> _readQ(ObjectReader f) {
  final q = f.required('q', const TextRule(minLength: 1));
  return f.build(() => q());
}

final class Found {
  const Found(this.q);
  final String q;

  static const contract = Contract<Found>(name: 'Found', schema: ObjectRule(_read), toData: _toData);

  static Checked<Found> _read(ObjectReader f) {
    final q = f.required('q', const TextRule());
    return f.build(() => Found(q()));
  }

  static Object? _toData(Found found) => {'q': found.q};
}

/// Answers with the text of the search.
final class SearchHandler extends ActionHandler<String> {
  const SearchHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.ok(Found.contract.of(Found(incoming)));
}

const search = Endpoint<String>.query(
  '/notes/search',
  name: 'SearchNotes',
  incoming: RequestContract<String>(name: 'IncomingSearchNotes', read: readSearch, body: BodyRule.required),
  authentication: Authentication.none,
  responses: {200: ResponseSpec.of(Found.contract)},
);

Checked<App<String, String>> build(Endpoint<String> endpoint) => App.build<String, String>(
  routes: [Route.of(endpoint, (_) => const SearchHandler())],
  root: 'root',
  work: const UnitOfWork.none(reason: 'no store'),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
);

Future<RawResponse> send(HttpMethod method, {Object? body}) async {
  final handled = await build(search).valueOrNull!.handle(
    RawRequest(
      method: method,
      uri: Uri.parse('/notes/search'),
      headers: Headers.of({if (body != null) 'content-type': 'application/json'}),
      body: body == null ? RequestBody.empty() : RequestBody.bytes(utf8.encode(jsonEncode(body))),
      meta: const RequestMeta(requestId: 'req_1', source: 'test'),
    ),
  );
  return handled.response;
}

void main() {
  test('Endpoint.query is a QUERY endpoint with no idempotency key', () {
    expect((search.method, search.method.value), (HttpMethod.query, 'QUERY'));
    expect(search.idempotency.usesKeys, isFalse);
    expect(SystemPolicy.standardMethods, contains(HttpMethod.query));
  });

  test('a QUERY route answers with its body read', () async {
    final response = await send(HttpMethod.query, body: {'q': 'milk'});
    expect(response.status, 200);
    expect(jsonDecode(utf8.decode(response.body.bytes!)), {'q': 'milk'});
  });

  test('a QUERY with a body that is not valid gives 400', () async {
    expect((await send(HttpMethod.query, body: {'q': ''})).status, 400);
  });

  test('a GET for a QUERY route gives 405, and Allow has QUERY', () async {
    final response = await send(HttpMethod.get);
    expect(response.status, 405);
    expect(response.headers.first('allow'), contains('QUERY'));
  });

  test('App.build fails for a QUERY endpoint that uses idempotency keys', () {
    const keyed = Endpoint<String>(
      name: 'SearchNotes',
      method: HttpMethod.query,
      path: '/notes/search',
      incoming: RequestContract<String>(name: 'IncomingSearchNotes', read: readSearch),
      authentication: Authentication.none,
      idempotency: Idempotency.required(),
      responses: {200: ResponseSpec.of(Found.contract)},
    );
    final issues = build(keyed).issuesOrNull!;
    expect(
      issues.map((issue) => issue.kind),
      contains(const Inconsistent(['method', 'idempotency'], 'query_takes_no_keys')),
    );
  });
}
