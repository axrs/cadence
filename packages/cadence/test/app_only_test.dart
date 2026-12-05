import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// Answers `204`, and keeps the name of its endpoint.
final class _Named extends ActionHandler<String> {
  _Named(this.seen);

  final List<String> seen;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    seen.add(ctx.endpoint.name);
    return const Reply.noContent();
  }
}

final _seen = <String>[];

Route<String, Object?> _route(String name, HttpMethod method) => Route<String, Object?>.of(
  Endpoint<String>(
    name: name,
    method: method,
    path: '/products/:id',
    incoming: const RequestContract<String>(name: 'IncomingId', read: _readId),
    authentication: .none,
    responses: const {204: ResponseSpec.empty()},
  ),
  (_) => _Named(_seen),
);

void main() {
  final get = _route('GetProduct', HttpMethod.get);
  final delete = _route('DeleteProduct', HttpMethod.delete);
  final app = App.build<Object?, Object?>(
    routes: [get, delete],
    root: null,
    work: const UnitOfWork.none(reason: 'a test of App.only'),
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  ).valueOrNull!;

  setUp(_seen.clear);

  RawRequest request(String method) => RawRequest(
    method: HttpMethod(method),
    uri: Uri.parse('http://localhost/products/p1'),
    headers: const Headers.empty(),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
  );

  test('the app of only some routes serves them, and gives 405 with Allow for the others', () async {
    final only = app.only([get]).valueOrNull!;
    expect(only.routes.map((route) => route.endpoint.name), ['GetProduct']);
    expect((await only.handle(request('GET'))).response.status, 204);
    final refused = (await only.handle(request('DELETE'))).response;
    expect(refused.status, 405);
    expect(refused.headers.first('allow'), 'GET, HEAD, OPTIONS');
    expect(_seen, ['GetProduct']);
    expect((await app.handle(request('DELETE'))).response.status, 204, reason: 'the first app does not change');
  });

  test('the app finds each route by its name, and gives every unknown name in one Fail', () {
    final copy = _route('GetProduct', HttpMethod.get);
    expect(app.only([copy, get]).valueOrNull!.routes.single, same(get));
    final failed = app.only([_route('Missing', HttpMethod.get), get, _route('Other', HttpMethod.put)]);
    expect(failed.issuesOrNull!.map((issue) => issue.at.pointer), ['/routes/Missing', '/routes/Other']);
    expect(failed.issuesOrNull!.first.kind, isA<NotFound>());
  });
}
