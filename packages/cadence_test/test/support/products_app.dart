/// A small app with one route, for the tests of the responses and the matchers.
library;

import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';

final class Product {
  const Product(this.id, this.name);
  final String id;
  final String name;

  static const contract = Contract<Product>(name: 'Product', schema: ObjectRule(_read), toData: _toData);

  static Checked<Product> _read(ObjectReader f) {
    final id = f.required('id', const TextRule(maxLength: 36, pattern: r'^prd_', patternName: 'product_id'));
    final name = f.required('name', const TextRule());
    return f.build(() => Product(id.value, name.value));
  }

  static Object? _toData(Product p) => {'id': p.id, 'name': p.name};
}

Checked<({String id, int limit})> readProduct(RequestReader r) {
  final id = r.path('id', const TextRule(maxLength: 36, pattern: r'^prd_', patternName: 'product_id'));
  final limit = r.queryOr('limit', const Integer(max: 10), 5);
  return r.build(() => (id: id.value, limit: limit.value));
}

/// `prd_1` is found, `prd_404` is missing, and `prd_500` is a broken row.
final class ProductHandler extends ActionHandler<({String id, int limit})> {
  @override
  Future<Reply> handle(({String id, int limit}) incoming, RequestContext ctx) async => switch (incoming.id) {
    'prd_404' => Reply.fail(NotFound('product', id: incoming.id)),
    'prd_500' => Reply.fail(const ContractViolation('products row', direction: .row)),
    'prd_raw' => Reply.ok(
      RawPayload(
        EncodedBody.stream(Stream.fromIterable([utf8.encode('a,'), utf8.encode('b')]), contentType: 'text/csv'),
      ),
    ),
    final id => Reply.ok(Product.contract.of(Product(id, 'Lamp'))),
  };
}

/// The route of `GetProduct`.
final productRoute = Route.of(
  const Endpoint<({String id, int limit})>(
    name: 'GetProduct',
    method: HttpMethod.get,
    path: '/products/:id',
    incoming: RequestContract(name: 'IncomingGetProduct', read: readProduct),
    authentication: .none,
    responses: {200: ResponseSpec.of(Product.contract)},
    issues: {NotFound.info},
  ),
  (deps) => ProductHandler(),
);

final app = App.build<Object?, Object?>(
  routes: [
    productRoute,
  ],
  root: null,
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

Future<MkResponse> send(MkRequest request) async =>
    MkResponse.read(await app.handle(request.toRaw().valueOrNull!), codecs: app.codecs);
