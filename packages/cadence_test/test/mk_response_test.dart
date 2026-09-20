import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final class Product {
  const Product(this.id, this.name);
  final String id;
  final String name;

  static const contract = Contract<Product>(name: 'Product', schema: ObjectRule(_read), toData: _toData);

  static Checked<Product> _read(ObjectReader f) {
    final id = f.required('id', const TextRule(pattern: r'^prd_', patternName: 'product_id'));
    final name = f.required('name', const TextRule());
    return f.build(() => Product(id(), name()));
  }

  static Object? _toData(Product p) => {'id': p.id, 'name': p.name};
}

Checked<({String id, int limit})> readProduct(RequestReader r) {
  final id = r.path('id', const TextRule(pattern: r'^prd_', patternName: 'product_id'));
  final limit = r.queryOr('limit', const Integer(max: 10), 5);
  return r.build(() => (id: id(), limit: limit()));
}

/// `prd_1` is found, `prd_404` is missing, and `prd_500` is a broken row.
final class ProductHandler extends ActionHandler<({String id, int limit})> {
  @override
  Future<Reply> handle(({String id, int limit}) incoming, RequestContext ctx) async => switch (incoming.id) {
    'prd_404' => Reply.fail(NotFound('product', incoming.id)),
    'prd_500' => Reply.fail(const ContractViolation('products row', direction: Direction.row)),
    'prd_raw' => Reply.ok(
      RawPayload(
        EncodedBody.stream(Stream.fromIterable([utf8.encode('a,'), utf8.encode('b')]), contentType: 'text/csv'),
      ),
    ),
    final id => Reply.ok(Product.contract.of(Product(id, 'Lamp'))),
  };
}

final app = App.build<Object?, Object?>(
  routes: [
    Route.of(
      const Endpoint<({String id, int limit})>(
        name: 'GetProduct',
        method: HttpMethod.get,
        path: '/products/:id',
        incoming: RequestContract(name: 'IncomingGetProduct', read: readProduct),
        authentication: Authentication.none,
        responses: {},
      ),
      (deps) => ProductHandler(),
    ),
  ],
  root: null,
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

Future<MkResponse> send(MkRequest request) async =>
    MkResponse.read(await app.handle(request.toRaw().valueOrNull!), codecs: app.codecs);

void main() {
  test('a 200 has the status, the headers, the media type and the decoded Data', () async {
    final res = await send(MkRequest.get('/products/prd_1'));
    expect(res.status, 200);
    expect(res.headers.first('x-request-id'), 'req_test');
    expect(res.contentType?.essence, 'application/json');
    expect(res.data, {'id': 'prd_1', 'name': 'Lamp'});
    expect(res.issues, isNull);
    expect(res.trace.terminalNode, Node.toContent);
  });

  test('as parses the Data with the public contract', () async {
    final res = await send(MkRequest.get('/products/prd_1'));
    final product = res.as(Product.contract).valueOrNull!;
    expect((product.id, product.name), ('prd_1', 'Lamp'));
  });

  test('a 404 problem has its Data, and the typed issues of the node that ended the request', () async {
    final res = await send(MkRequest.get('/products/prd_404'));
    expect(res.status, 404);
    expect(res.contentType?.essence, 'application/problem+json');
    expect((res.data! as Map)['status'], 404);
    final issue = res.issues!.single;
    expect(issue.kind, isA<NotFound>());
    expect((issue.kind as NotFound).id, 'prd_404');
    expect(res.as(Product.contract).isFail, isTrue);
  });

  test('a 400 has every issue, and the issues agree with the problem body', () async {
    final res = await send(MkRequest.get('/products/nope?limit=99'));
    expect(res.status, 400);
    expect([for (final issue in res.issues!) issue.pointer], ['/path/id', '/query/limit']);
    final body = [for (final issue in (res.data! as Map)['issues'] as List) (issue as Map)['code']];
    expect([for (final issue in res.issues!) issue.code], body);
  });

  test('an internal issue is cadence.internal, as the client sees it', () async {
    final res = await send(MkRequest.get('/products/prd_500'));
    expect(res.status, 500);
    expect([for (final issue in res.issues!) issue.code], ['cadence.internal']);
    final full = res.trace.steps.whereType<NodeVisited>().last.issues!;
    expect(full.single.code, 'cadence.contract_violation');
  });

  test('a stream body is read one time, and a body with no codec gives a Fail in decoded', () async {
    final res = await send(MkRequest.get('/products/prd_raw'));
    expect(utf8.decode(res.bytes), 'a,b');
    expect(res.data, isNull);
    expect(res.decoded.issuesOrNull!.single.code, 'cadence.unsupported_media_type');
  });

  test('an empty body decodes as null', () async {
    final res = await MkResponse.read(
      Handled(
        const RawResponse(status: 204),
        (await app.handle(MkRequest.get('/products/prd_1').toRaw().valueOrNull!)).trace,
      ),
    );
    expect(
      (res.decoded.valueOrNull, res.contentType, res.toString()),
      (null, null, 'MkResponse(204, no content type, 0 bytes)'),
    );
  });
}
