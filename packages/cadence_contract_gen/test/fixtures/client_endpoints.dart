// The endpoints of the tests of the client results. The builder writes client_endpoints.responses.g.dart.
import 'package:cadence_contract/cadence_contract.dart';

/// The incoming value of the endpoints.
final class IncomingProductId {
  /// Makes the value.
  const IncomingProductId(this.id);

  /// The identifier of the product.
  final String id;

  static Checked<IncomingProductId> _read(RequestReader r) {
    final id = r.path('id', const TextRule());
    return r.build(() => IncomingProductId(id()));
  }

  static ClientRequestParts _toRequest(IncomingProductId value) => ClientRequestParts(path: {'id': value.id});

  /// The contract of the value.
  static const contract = RequestContract<IncomingProductId>(
    name: 'IncomingProductId',
    read: _read,
    toRequest: _toRequest,
  );
}

/// A product.
final class OutgoingProduct {
  /// Makes the product.
  const OutgoingProduct(this.id, this.name);

  /// The identifier of the product.
  final String id;

  /// The name of the product.
  final String name;

  static Checked<OutgoingProduct> _read(ObjectReader f) {
    final id = f.required('id', const TextRule(minLength: 1));
    final name = f.required('name', const TextRule());
    return f.build(() => OutgoingProduct(id(), name()));
  }

  static Object? _toData(OutgoingProduct value) => {'id': value.id, 'name': value.name};

  /// The contract of the product.
  static const contract = Contract<OutgoingProduct>(
    name: 'OutgoingProduct',
    schema: ObjectRule(_read),
    toData: _toData,
  );
}

/// `GET /products/:id`: 200 with the product and its `etag`, 304 with no body, and 404.
const getProduct = Endpoint<IncomingProductId>.get(
  '/products/:id',
  name: 'GetProduct',
  incoming: IncomingProductId.contract,
  authentication: Authentication.none,
  responses: {
    200: ResponseSpec.of(OutgoingProduct.contract, headers: {'etag'}),
    304: ResponseSpec.empty(name: 'ProductNotModified'),
  },
  issues: {NotFound.info},
);

/// `POST /products/:id/copies`: 201 with the copy and its `location`, and 202 with no body.
const copyProduct = Endpoint<IncomingProductId>.post(
  '/products/:id/copies',
  name: 'CopyProduct',
  incoming: IncomingProductId.contract,
  authentication: Authentication.none,
  responses: {
    201: ResponseSpec.of(OutgoingProduct.contract, headers: {'location', 'x-copy-count'}, name: 'ProductCopied'),
    202: ResponseSpec.empty(name: 'CopyPending'),
  },
  idempotency: Idempotency.notApplicable(reason: 'Each call makes a new copy.'),
);

/// Not an endpoint. The generator ignores it.
const pageSize = 20;
