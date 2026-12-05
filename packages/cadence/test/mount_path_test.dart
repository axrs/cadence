import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// Answers `204`, and keeps the path that the handler saw.
final class _Seen extends ActionHandler<String> {
  _Seen(this.ids);

  final List<String> ids;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    ids.add(incoming);
    return const Reply.noContent();
  }
}

void main() {
  final ids = <String>[];
  final lines = <String>[];
  final app = App.build<Object?, Object?>(
    routes: [
      Route<String, Object?>.of(
        const Endpoint<String>.get(
          '/products/:id',
          name: 'GetProduct',
          incoming: RequestContract<String>(name: 'IncomingGetProduct', read: _readId),
          authentication: .none,
          responses: {204: ResponseSpec.empty()},
        ),
        (_) => _Seen(ids),
      ),
    ],
    root: null,
    work: const UnitOfWork.none(reason: 'a test of the mount path'),
    observability: Observability(logs: LogPolicy.json(write: lines.add)),
  ).valueOrNull!;

  RawRequest request(String method, String path, {String mount = ''}) => RawRequest(
    method: HttpMethod(method),
    uri: Uri.parse('http://localhost$path'),
    headers: const Headers.empty(),
    body: RequestBody.empty(),
    meta: RequestMeta(requestId: const RequestId('req_1'), source: 'test', mountPath: mount),
  );

  test('routePath is the path without the mount path', () {
    expect(request('GET', '/api/products/p1', mount: '/api').routePath, '/products/p1');
    expect(request('GET', '/api', mount: '/api').routePath, '/');
    expect(request('GET', '/apiary/x', mount: '/api').routePath, '/apiary/x');
    expect(request('GET', '/products/p1').routePath, '/products/p1');
  });

  test('the routes match the path without the mount, and the log keeps the full path', () async {
    final handled = await app.handle(request('GET', '/api/products/p1', mount: '/api'));
    expect(handled.response.status, 204);
    expect(ids, ['p1']);
    expect(lines.last, contains('"path":"/api/products/p1"'));
  });

  test('under the mount, the app gives its own 404 and 405', () async {
    expect((await app.handle(request('GET', '/api/nothing', mount: '/api'))).response.status, 404);
    final refused = await app.handle(request('POST', '/api/products/p1', mount: '/api'));
    expect(refused.response.status, 405);
    expect(refused.response.headers.first('allow'), contains('GET'));
  });
}
