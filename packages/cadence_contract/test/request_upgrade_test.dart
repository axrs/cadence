import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// The body of the version 1: a `sku` and a `name`.
typedef ProductV1 = ({String sku, String name});

/// The value of the version 2: a `sku`, a `title` and a `subtitle`.
typedef Product = ({String sku, String title, String? subtitle});

Checked<ProductV1> readV1Body(ObjectReader f) {
  final sku = f.required('sku', const TextRule(minLength: 1));
  final name = f.required('name', const TextRule(minLength: 1));
  return f.build(() => (sku: sku.value, name: name.value));
}

Checked<ProductV1> readV1(RequestReader r) {
  final body = r.body(const ObjectRule(readV1Body));
  return r.build(() => body.value);
}

ClientRequestParts toV1Request(ProductV1 value) => ClientRequestParts(body: {'sku': value.sku, 'name': value.name});

const createProductV1 = RequestContract<ProductV1>(
  name: 'IncomingCreateProductV1',
  read: readV1,
  body: .required,
  toRequest: toV1Request,
);

final upgraded = createProductV1.upgrade<Product>((v1) => (sku: v1.sku, title: v1.name, subtitle: null));

void main() {
  test('reads the old shape, and gives the value of the new shape', () {
    final result = upgraded.parse(const RequestParts(body: DecodedBody({'sku': 'SKU-1', 'name': 'Lamp'})));
    expect(result.valueOrNull, (sku: 'SKU-1', title: 'Lamp', subtitle: null));
  });

  test('gives the issues of the old shape, and does not call the upgrade', () {
    var calls = 0;
    final counted = createProductV1.upgrade<Product>((v1) {
      calls++;
      return (sku: v1.sku, title: v1.name, subtitle: null);
    });
    final result = counted.parse(const RequestParts(body: DecodedBody({'sku': 'SKU-1'})));
    expect(
      [for (final issue in result.issuesOrNull!) (issue.pointer, issue.code)],
      [
        ('/body/name', 'cadence.required'),
      ],
    );
    expect(calls, 0);
  });

  test('an upgrade that throws gives Unexpected', () {
    final broken = createProductV1.upgrade<Product>((_) => throw StateError('no'));
    final result = broken.parse(const RequestParts(body: DecodedBody({'sku': 'SKU-1', 'name': 'Lamp'})));
    expect(result.issuesOrNull!.single.kind, isA<Unexpected>());
  });

  test('keeps the name, the body rule and the description of the old shape', () {
    expect(upgraded.name, 'IncomingCreateProductV1');
    expect(upgraded.body, BodyRule.required);
    expect(upgraded.describe().toData(), createProductV1.describe().toData());
    expect('$upgraded', 'RequestContract(IncomingCreateProductV1, upgraded)');
  });

  test('has no toRequest, and a client uses upgradedFrom', () {
    expect(upgraded.toRequest, isNull);
    expect(upgraded.upgradedFrom, same(createProductV1));
    expect(createProductV1.upgradedFrom, isNull);
  });
}
