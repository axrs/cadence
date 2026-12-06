import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final class SkuTaken extends DomainIssue {
  const SkuTaken();

  static const info = IssueInfo<SkuTaken>('shop.sku_taken', status: 409);

  @override
  IssueInfo<SkuTaken> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

/// A domain kind whose code is the code of `NotFound` in the namespace `shop`.
final class ShopNotFound extends DomainIssue {
  const ShopNotFound();

  static const info = IssueInfo<ShopNotFound>('shop.not_found', status: 404);

  @override
  IssueInfo<ShopNotFound> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule(maxLength: 5));
  return r.build(() => id.value);
}

/// The id of the request decides the reply.
final class _Handler extends ActionHandler<String> {
  _Handler(Object? _);

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (incoming) {
    'taken' => Reply.fail(const SkuTaken()),
    'gone' => Reply.fail(const NotFound('item', id: 'gone')),
    _ => const Reply.noContent(),
  };
}

Route<Object?, Object?> _route(Set<IssueInfo> issues) => Route<Object?, Object?>.of(
  Endpoint<String>(
    name: 'TakeItem',
    method: HttpMethod.get,
    path: '/items/:id',
    incoming: const RequestContract<String>(name: 'IncomingTakeItem', read: _readId),
    authentication: .none,
    responses: const {204: ResponseSpec.empty()},
    issues: issues,
  ),
  _Handler.new,
);

MkApp<Object?> _app(String namespace) => MkApp<Object?>(
  routes: [
    _route({SkuTaken.info, NotFound.info}),
  ],
  deps: null,
  work: const UnitOfWork.none(reason: 'a test of the namespace'),
  namespace: namespace,
);

Checked<App<Object?, Object?>> _build(String namespace, Set<IssueInfo> issues) => App.build<Object?, Object?>(
  routes: [_route(issues)],
  root: null,
  work: const UnitOfWork.none(reason: 'a test of the namespace'),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
  namespace: namespace,
);

/// The pointers of the startup issues of [built], or an empty list for a `Pass`.
List<String?> _pointers(Checked<App<Object?, Object?>> built) => switch (built) {
  Pass() => const [],
  Fail(:final issues) => [for (final issue in issues) issue.at.pointer],
};

void main() {
  test('the default namespace keeps the codes of the framework', () async {
    final app = _app('cadence');
    expect(app.app.namespace, 'cadence');
    expect(await app.send(MkRequest.get('/items/gone')), hasIssue(code: 'cadence.not_found'));
  });

  test('a namespace changes the codes of the framework in a problem', () async {
    final app = _app('shop');
    expect(await app.send(MkRequest.get('/items/gone')), hasIssue(code: 'shop.not_found'));
    expect(await app.send(MkRequest.get('/items/toolong')), hasIssue(code: 'shop.too_large', pointer: '/path/id'));
    expect(await app.send(MkRequest.get('/nothing')), hasIssue(code: 'shop.not_found'));
  });

  test('the problem body has the codes in the namespace', () async {
    final res = await _app('shop').send(MkRequest.get('/items/gone'));
    expect(res.data, containsPair('issues', [containsPair('code', 'shop.not_found')]));
  });

  test('a namespace does not change the code of a domain kind', () async {
    final app = _app('acme');
    expect(await app.send(MkRequest.get('/items/taken')), hasIssue(code: 'shop.sku_taken'));
  });

  for (final namespace in ['', 'Shop', '1shop', 'shop.v2', 'my-shop']) {
    test('the build fails for the namespace "$namespace", which is not a lowercase name', () {
      expect(_pointers(_build(namespace, {SkuTaken.info})), ['/settings/namespace']);
    });
  }

  test('the build passes for a lowercase name with an underscore and a digit', () {
    expect(_build('my_shop2', {SkuTaken.info}), isA<Pass<App<Object?, Object?>>>());
  });

  test('the build fails if a code of the framework in the namespace is the code of a domain kind', () {
    expect(_pointers(_build('shop', {ShopNotFound.info, NotFound.info})), ['/settings/namespace']);
    expect(_build('cadence', {ShopNotFound.info, NotFound.info}), isA<Pass<App<Object?, Object?>>>());
  });
}
