import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

/// Answers `204` with the header `x-route`, the name of its endpoint.
final class NamedHandler extends ActionHandler<String> {
  const NamedHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async =>
      Reply.noContent(headers: Headers.of({'x-route': ctx.endpoint.name}));
}

const v1 = ApiVersion.major(1);
const v2 = ApiVersion.major(2);

Route<Object?, String> route(String name, HttpMethod method, String path, Versions versions) => Route.of(
  Endpoint<String>(
    name: name,
    method: method,
    path: path,
    incoming: const RequestContract<String>(name: 'Incoming', read: readNothing),
    authentication: .none,
    responses: const {
      204: ResponseSpec.empty(headers: {'x-route'}),
    },
    idempotency: method == HttpMethod.post ? const Idempotency.notApplicable(reason: 'a test') : .none,
    versions: versions,
  ),
  (_) => const NamedHandler(),
);

final policy = VersionPolicy(
  scheme: .major,
  versions: [
    VersionInfo(v1, released: DateTime.utc(2026)),
    VersionInfo(v2, released: DateTime.utc(2026, 6)),
  ],
);

Checked<App<String, String>> build(List<Route<Object?, String>> routes, {VersionPolicy? versions}) =>
    App.build<String, String>(
      routes: routes,
      root: 'root',
      work: const UnitOfWork.none(reason: 'no store'),
      versions: versions ?? policy,
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    );

final app = build([
  route('SearchV1', HttpMethod.get, '/search', const Versions.range(from: v1, until: v2)),
  route('Search', HttpMethod.get, '/search', const Versions.from(v2)),
  route('Reindex', HttpMethod.post, '/search', const Versions.from(v2)),
  route('Legacy', HttpMethod.get, '/legacy', const Versions.range(from: v1, until: v2)),
]).valueOrNull!;

Future<RawResponse> send(HttpMethod method, String target) async => (await app.handle(
  RawRequest(
    method: method,
    uri: Uri.parse(target),
    headers: const Headers.empty(),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
  ),
)).response;

Map<String, Object?> issueOf(RawResponse response) =>
    ((jsonDecode(utf8.decode(response.body.bytes!)) as Map)['issues']! as List).single as Map<String, Object?>;

void main() {
  test('a request goes to the route that serves its version', () async {
    expect((await send(HttpMethod.get, '/v1/search')).headers.first('x-route'), 'SearchV1');
    expect((await send(HttpMethod.get, '/v2/search')).headers.first('x-route'), 'Search');
    expect((await send(HttpMethod.get, '/search')).headers.first('x-route'), 'SearchV1');
  });

  test('a path that exists in a different version gives 404 with the hint AvailableIn', () async {
    final response = await send(HttpMethod.get, '/v2/legacy');
    expect(response.status, 404);
    expect(
      issueOf(response),
      containsPair('hint', {
        'availableIn': ['1'],
      }),
    );
  });

  test('a path that exists in no version gives 404 with no hint', () async {
    final response = await send(HttpMethod.get, '/v2/nothing');
    expect(response.status, 404);
    expect(issueOf(response).containsKey('hint'), isFalse);
  });

  test('405 and OPTIONS give the methods of the version', () async {
    final post = await send(HttpMethod.post, '/v1/search');
    expect(post.status, 405);
    expect(post.headers.first('allow'), 'GET, HEAD, OPTIONS');
    expect((await send(HttpMethod.options, '/v1/search')).headers.first('allow'), 'GET, HEAD, OPTIONS');
    expect((await send(HttpMethod.options, '/v2/search')).headers.first('allow'), 'GET, POST, HEAD, OPTIONS');
    expect((await send(HttpMethod.post, '/v2/search')).headers.first('x-route'), 'Reindex');
  });

  group('App.build fails for the versions of a route in a different scheme', () {
    const dated = Versions.from(ApiVersion.dated(Date(2026, 1, 1)));

    test('of the scheme major of the app', () {
      final issues = build([route('Search', HttpMethod.get, '/search', dated)]).issuesOrNull!;
      expect(issues.map((issue) => (issue.hint! as Because).reason), [
        'Search: the versions Versions.from(2026-01-01) are not in the scheme major of the app.',
      ]);
    });

    test('of a single version', () {
      final built = build([route('Search', HttpMethod.get, '/search', dated)], versions: const VersionPolicy.single());
      expect(built.isFail, isTrue);
    });
  });
}
