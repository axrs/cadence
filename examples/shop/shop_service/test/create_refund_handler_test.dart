/// Tests `CreateRefundHandler` through the real app on the seed of a local root.
///
/// The tests show each result of a refund: `201`, `202` for an approval, and the refusals of each step.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

/// A staff member who can refund in the shop `shp_1`.
const agent = StaffUser(
  'usr_agent',
  memberships: {
    'shp_1': Membership(shopId: 'shp_1', role: .supportAgent),
    'shp_2': Membership(shopId: 'shp_2', role: .supportAgent),
  },
);

/// The idempotency key of each refund request.
const key = '4f9c2a3e-6b1d-4f0e-9d0a-2f5a7c1e8b11';

/// The scope of a refund of [quantity] units of the line `lin_1`.
Map<String, Object?> lines(int quantity) => {
  'scope': {
    'type': 'lines',
    'lines': [
      {'lineId': 'lin_1', 'quantity': quantity},
    ],
  },
  'reason': 'damaged',
};

/// The [placed] order with the status cancelled.
Order _cancelled(Order placed) => Order(
  id: placed.id,
  shopId: placed.shopId,
  placedBy: placed.placedBy,
  status: .cancelled,
  paidAt: placed.paidAt,
  currency: placed.currency,
  version: placed.version,
  lines: placed.lines,
);

/// A root with the seed products and the one [order].
ShopRoot _rootWith(Order order) => ShopRoot(
  database: MemoryDatabase(products: seedProducts, orders: [order]),
  events: LogEventBus(write: (_) {}),
  clock: MkClock(DateTime.utc(2026, 12, 8)),
);

void main() {
  late ShopRoot root;

  setUp(() {
    root = ShopRoot(
      database: MemoryDatabase(products: seedProducts, orders: seedOrders),
      events: LogEventBus(write: (_) {}),
      clock: MkClock(DateTime.utc(2026, 12, 8)),
    );
  });

  /// Sends the [request] to the app of the root, as the staff member [as].
  Future<MkResponse> send(MkRequest request, {StaffUser as = agent}) async {
    final app = buildShopApp(
      root,
      auth: MkAuthenticator<ShopDeps>.as(as, scopes: {'refunds:write'}),
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    ).valueOrNull!;
    final handled = await app.handle(request.toRaw(codecs: app.codecs).valueOrNull!);
    // These tests call `App.handle`, so record the issue coverage as the strict `MkApp` does.
    IssueCoverage.shared.record(app.routes, handled);
    await handled.afterResponse?.call();
    return MkResponse.read(handled, codecs: app.codecs);
  }

  /// A refund request on the [order] of the [shop], with an `If-Match` of version 1 by default.
  MkRequest refund(Map<String, Object?> body, {String order = 'ord_1', String shop = 'shp_1', String? ifMatch}) {
    final request = MkRequest.post('/shops/$shop/orders/$order/refunds', data: body).idempotencyKey(key);
    return request.header('if-match', ifMatch ?? '"$order.1"');
  }

  /// The order [id] of the shop `shp_1`, as the committed rows have it.
  Future<Order> order(String id) async => (await root.database!.orders.findInShop('shp_1', id)).valueOrNull!;

  group('a refund to the limit', () {
    late MkResponse res;
    setUp(() async => res = await send(refund(lines(2))));

    test('gives 201 with the refund, its location and its tag', () {
      expect(res, allOf(hasStatus(201), hasContract(OutgoingRefund.contract)));
      expect(res, allOf(hasHeader('location', ['/shops/shp_1/refunds/rfd_1']), hasHeader('etag', ['"rfd_1.1"'])));
      expect(res.data, containsPair('status', 'processing'));
      expect(res.data, containsPair('total', {'amount': '100.00', 'currency': 'AUD'}));
    });

    test('records RefundRequested in the outbox', () {
      expect(res.effects.single, isRecordedEffect<RefundRequested>(status: EffectStatus.stored));
      expect(root.database!.outbox.entries.map((e) => (e.type, e.status)), [('RefundRequested', 'pending')]);
    });

    test('changes the order', () async {
      final changed = await order('ord_1');
      expect((changed.version, changed.refundedMinor, changed.lines.first.refundedQuantity), (2, 10000, 2));
    });
  });

  test('a refund over the limit gives 202 with the approval, and records RefundApprovalRequested', () async {
    final res = await send(
      refund({
        'scope': {'type': 'full'},
        'reason': 'damaged',
      }),
    );
    expect(res, allOf(hasStatus(202), hasHeader('location', ['/shops/shp_1/refunds/rfd_1'])));
    expect(res.data, containsPair('status', 'pendingApproval'));
    expect(
      res.data,
      containsPair('approval', {
        'reasons': ['overLimit'],
        'requiredPermission': 'refunds.approve',
      }),
    );
    expect(res.effects.single, isRecordedEffect<RefundApprovalRequested>());
  });

  test('a user who is not a member gets 404, and a viewer gets 403', () async {
    expect(await send(refund(lines(1)), as: const StaffUser('usr_other')), hasStatus(404));
    const viewer = StaffUser(
      'usr_viewer',
      memberships: {'shp_1': Membership(shopId: 'shp_1', role: .viewer)},
    );
    final res = await send(refund(lines(1)), as: viewer);
    expect(res, allOf(hasStatus(403), hasIssue(code: 'cadence.forbidden', params: {'permission': 'refunds.create'})));
  });

  test('a shop whose plan has no refunds gives 402 to a member', () async {
    final res = await send(refund(lines(1), shop: 'shp_2', order: 'ord_3'));
    expect(res, allOf(hasStatus(402), hasIssue(code: 'cadence.payment_required')));
  });

  test('an order of an other shop gives 404, and a staff member cannot refund an own order', () async {
    expect(await send(refund(lines(1), order: 'ord_3')), hasStatus(404));
    const customer = StaffUser(
      'usr_customer',
      memberships: {'shp_1': Membership(shopId: 'shp_1', role: .supportAgent)},
    );
    expect(
      await send(refund(lines(1), order: 'ord_2'), as: customer),
      allOf(hasStatus(403), hasIssue(code: 'shop.self_refund_forbidden')),
    );
  });

  test('If-Match is required, and a stale ETag gives 412 and changes nothing', () async {
    final missing = MkRequest.post('/shops/shp_1/orders/ord_1/refunds', data: lines(1)).idempotencyKey(key);
    expect(await send(missing), hasStatus(428));
    expect(await send(refund(lines(1), ifMatch: '"ord_1.7"')), hasStatus(412));
    expect((await order('ord_1')).version, 1);
  });

  test('a quantity that is not refundable gives 409 at its pointer, and changes nothing', () async {
    final res = await send(refund(lines(4)));
    expect(res, allOf(hasStatus(409), hasNoEffects));
    expect(
      res.issues,
      hasOnlyIssues([hasIssue(code: 'shop.refund_quantity_exceeded', pointer: '/body/scope/lines/0/quantity')]),
    );
    expect((await order('ord_1')).version, 1);
  });

  test('an order that is cancelled gives 409 at the order, and changes nothing', () async {
    root = _rootWith(_cancelled(seedOrders.first));
    final res = await send(refund(lines(1)));
    expect(res, allOf(hasStatus(409), hasNoEffects));
    expect(
      res.issues,
      hasOnlyIssues([
        hasIssue(code: 'shop.order_not_refundable', params: {'status': 'cancelled'}),
      ]),
    );
    expect((await order('ord_1')).status, OrderStatus.cancelled);
  });
}
