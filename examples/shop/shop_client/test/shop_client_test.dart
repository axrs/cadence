import 'package:cadence_contract/cadence_contract.dart';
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

/// Gives the text that the form of a new product shows for the [issue]. Each declared issue has a case.
String _messageOf(CreateProductIssue issue) => switch (issue) {
  CreateProductSkuTaken(:final kind) => 'The SKU ${kind.sku} is not free.',
  CreateProductUnknownSupplier(:final kind) => 'There is no supplier ${kind.supplierId}.',
  CreateProductSupplierInactive() => 'The supplier is not active.',
  CreateProductPublishRequiresImage() => 'Add an image before you publish the product.',
  CreateProductForbidden() => 'You cannot make products.',
  CreateProductOtherIssue(issue: Issue(kind: ClientUpgradeRequired(:final minimum))) => 'Upgrade to $minimum.',
  CreateProductOtherIssue(:final issue) => 'Refused: ${issue.code}.',
};

/// The answer of the server with a problem of the [status], with the code, the pointer and the params of each issue.
MkAnswer _problem(int status, List<(String, String?, Map<String, Object?>)> issues) => MkAnswer.json(status, {
  'issues': [
    for (final (code, pointer, params) in issues)
      {'code': code, 'source': 'body', 'pointer': ?pointer, 'params': params},
  ],
}).copyWith(headers: treble.Headers.of({'content-type': 'application/problem+json'}));

void main() {
  late MkWire wire;
  late CadenceClient client;

  setUp(() {
    wire = MkWire();
    client = CadenceClient(
      api: treble.Api(base: Uri.parse('https://shop.test'), wire: wire),
      // An interceptor of the shop gives this kind for each endpoint, so no endpoint declares it.
      issues: IssueCatalog.standard().withDomain([ClientUpgradeRequired.info]),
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

  test('the typed call of createProduct gives a class for each declared issue, at its field', () async {
    wire
      ..next(
        _problem(400, [
          ('shop.sku_taken', '/body/sku', {'sku': 'LAMP-1'}),
          ('shop.unknown_supplier', '/body/supplierId', {'supplierId': 's1'}),
          ('cadence.required', '/body/name', const {}),
        ]),
      )
      ..next(
        _problem(400, [
          ('shop.client_upgrade_required', null, const {'minimum': 7}),
        ]),
      );
    const incoming = IncomingCreateProduct(
      sku: 'LAMP-1',
      name: '',
      price: IncomingMoney(amount: '19.95', currency: 'EUR'),
      supplierId: 's1',
    );
    final refused = (await createProductTyped(client, incoming)).valueOrNull! as CreateProductProblem;
    expect(
      {for (final typed in refused.issues) typed.issue.pointer: _messageOf(typed)},
      {
        '/body/sku': 'The SKU LAMP-1 is not free.',
        '/body/supplierId': 'There is no supplier s1.',
        '/body/name': 'Refused: cadence.required.',
      },
    );
    final old = (await createProductTyped(client, incoming)).valueOrNull! as CreateProductProblem;
    expect(old.issues.map(_messageOf), ['Upgrade to 7.']);
  });
}
