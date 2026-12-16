import 'package:cadence_treble/cadence_treble.dart';
import 'package:shop_client/shop_client.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:test/test.dart';
import 'package:treble/mock.dart';
import 'package:treble/treble.dart' as treble;

/// A product of the shop, as the server writes it in JSON.
const _lamp = {
  'id': 'prd_1',
  'sku': 'LAMP-1',
  'name': 'Lamp',
  'description': null,
  'price': {'amount': '19.95', 'currency': 'EUR'},
  'images': null,
  'updatedAt': '2026-12-16T00:00:00Z',
};

/// Gives the name of the product, or why there is none. Each documented status of `GetProduct` has a case.
String _describe(GetProductResponse response) => switch (response) {
  GetProduct200(:final body) => body.name,
  GetProduct304() => 'not modified',
  GetProductProblem(:final problem) => 'problem ${problem.status}',
};

void main() {
  late MkWire wire;
  late CadenceClient client;

  setUp(() {
    wire = MkWire();
    client = CadenceClient(
      api: treble.Api(base: Uri.parse('https://shop.test'), wire: wire),
      retry: const ClientRetry.none(),
    );
  });

  test('the typed call of getProduct gives a class for each documented status', () async {
    wire
      ..next(
        MkAnswer.json(200, _lamp).copyWith(headers: treble.Headers.of({'content-type': 'application/json'})),
      )
      ..next(MkAnswer(status: 304));
    const incoming = IncomingGetProduct(productId: 'prd_1');
    expect(_describe((await getProductTyped(client, incoming)).valueOrNull!), 'Lamp');
    expect(_describe((await getProductTyped(client, incoming)).valueOrNull!), 'not modified');
    expect(getProductTyped.unmapped, isEmpty);
  });
}
