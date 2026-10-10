import 'package:cadence_contract/cadence_contract.dart';

/// The incoming value of the test endpoints.
final class IncomingProduct {
  const IncomingProduct(this.id, {this.include = const [], this.name});
  final String id;
  final List<String> include;
  final String? name;

  static Checked<IncomingProduct> _read(RequestReader r) {
    final id = r.path('id', const TextRule());
    return r.build(() => IncomingProduct(id()));
  }

  static ClientRequestParts _toRequest(IncomingProduct v) => ClientRequestParts(
    path: {'id': v.id},
    query: {if (v.include.isNotEmpty) 'include': v.include},
    headers: {'x-tenant': 'shop_1'},
    body: v.name == null ? null : {'name': v.name},
  );

  static const contract = RequestContract<IncomingProduct>(
    name: 'IncomingProduct',
    read: _read,
    toRequest: _toRequest,
  );
}

/// The outgoing value of the test endpoints.
final class OutgoingProduct {
  const OutgoingProduct(this.id, this.name);
  final String id;
  final String name;

  static const contract = Contract<OutgoingProduct>(
    name: 'OutgoingProduct',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<OutgoingProduct> _read(ObjectReader f) {
    final id = f.required('id', const TextRule(minLength: 1));
    final name = f.required('name', const TextRule());
    return f.build(() => OutgoingProduct(id(), name()));
  }

  static Object? _toData(OutgoingProduct p) => {'id': p.id, 'name': p.name};
}

/// `GET /products/:id`: 200 with a product, 202 with no body.
const getProduct = Endpoint<IncomingProduct>.get(
  '/products/:id',
  name: 'GetProduct',
  incoming: IncomingProduct.contract,
  authentication: Authentication.none,
  responses: {200: ResponseSpec.of(OutgoingProduct.contract), 202: ResponseSpec.empty()},
  issues: {NotFound.info},
);

/// `PUT /products/:id`: 200 with the product.
const putProduct = Endpoint<IncomingProduct>.put(
  '/products/:id',
  name: 'PutProduct',
  incoming: IncomingProduct.contract,
  authentication: Authentication.none,
  responses: {200: ResponseSpec.of(OutgoingProduct.contract)},
);
