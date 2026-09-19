import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

// The annotations must compile on the targets that the generator reads.

@IssueCode('shop.sku_taken', status: 409)
final class SkuTaken {
  const SkuTaken();
}

final class IncomingOrder {
  const IncomingOrder({required this.billing, required this.session});

  @Present()
  final Map<String, Object?>? billing;

  @CookieParam('session')
  final String? session;
}

void main() {
  test('the annotations are const and keep their arguments', () {
    const cookie = CookieParam('session');
    const code = IssueCode('shop.sku_taken', status: 409);
    expect(cookie.name, 'session');
    expect((code.code, code.status), ('shop.sku_taken', 409));
    expect(identical(const Present(), const Present()), isTrue);
  });

  test('annotated declarations compile and work as usual', () {
    const order = IncomingOrder(billing: null, session: 'abc');
    expect((order.billing, order.session), (null, 'abc'));
    expect(const SkuTaken(), isA<SkuTaken>());
  });
}
