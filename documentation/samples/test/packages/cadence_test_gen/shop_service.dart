// A small shop for the samples of `cadence_test_gen`. In an app, this code is in the service package.
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A product of the shop.
final class Product {
  /// Makes a product.
  const Product(this.id, this.name);

  /// The id of the product.
  final String id;

  /// The name of the product.
  final String name;

  /// The contract of a product.
  static const contract = Contract<Product>(name: 'Product', schema: ObjectRule(_read), toData: _toData);

  static Checked<Product> _read(ObjectReader f) {
    final id = f.required('id', const TextRule());
    final name = f.required('name', const TextRule());
    return f.build(() => Product(id.value, name.value));
  }

  static Object? _toData(Product product) => {'id': product.id, 'name': product.name};
}

/// The store of the products. Each method gives a `Fail` if the database fails.
abstract interface class ProductStore {
  /// Gives the product with the [id], or `null`.
  Future<Checked<Product?>> findById(String id);

  /// Saves the [product].
  Future<Checked<void>> save(Product product);
}

/// The dependencies of the shop.
final class ShopDeps {
  /// Makes the dependencies.
  const ShopDeps({required this.products});

  /// The store of the products.
  final ProductStore products;
}

Checked<String> _readProductId(RequestReader r) {
  final id = r.path('productId', const TextRule());
  return r.build(() => id.value);
}

/// `GET /products/:productId`.
const getProduct = Endpoint<String>(
  name: 'GetProduct',
  method: HttpMethod.get,
  path: '/products/:productId',
  incoming: RequestContract<String>(name: 'IncomingGetProduct', read: _readProductId),
  authentication: .none,
  responses: {200: ResponseSpec.of(Product.contract)},
  issues: {NotFound.info},
);

/// Gives the product, or `404`.
final class GetProductHandler extends ActionHandler<String> {
  /// Makes the handler.
  const GetProductHandler(this.products);

  /// The store of the products.
  final ProductStore products;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.from(
    await products.findById(incoming),
    (product) =>
        product == null ? Reply.fail(NotFound('product', id: incoming)) : Reply.ok(Product.contract.of(product)),
  );
}

/// The routes of the shop.
final shopRoutes = <Route<Object?, ShopDeps>>[
  Route<String, ShopDeps>.of(getProduct, (deps) => GetProductHandler(deps.products)),
];
