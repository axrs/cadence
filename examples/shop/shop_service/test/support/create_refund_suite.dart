/// The CreateRefund suite, on each database of the shop.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'create_product_suite.dart';

/// The shop on one database, for [runCreateRefundSuite].
abstract interface class RefundShopUnderTest implements ShopUnderTest {
  /// The clock of the root. Each test starts at [start].
  MkClock get clock;

  /// The version of the order [orderId] of the shop `shp_1`.
  Future<int> orderVersion(String orderId);

  /// The number of refunds that the database keeps.
  Future<int> refundCount();
}

/// The time at the start of each test: seven days after the payment of the seed orders.
final start = DateTime.utc(2026, 12, 8);

/// A staff member with the [role] in the shop [shopId].
StaffUser staffIn(String shopId, ShopRole role, {bool suspended = false, String id = 'usr_staff'}) => StaffUser(
  id,
  memberships: {shopId: Membership(shopId: shopId, role: role, suspended: suspended)},
);

/// The idempotency key of each refund request.
const _key = '4f9c2a3e-6b1d-4f0e-9d0a-2f5a7c1e8b11';

/// The scope of a refund of the [lines], each as the id of the line and a quantity.
Map<String, Object?> _lines(List<(String, int)> lines) => {
  'type': 'lines',
  'lines': [
    for (final (id, quantity) in lines) {'lineId': id, 'quantity': quantity},
  ],
};

/// The scope of a full refund.
const _full = {'type': 'full'};

/// Runs the CreateRefund suite on the shop that [build] makes. The suite calls [build] one time for each
/// test.
///
/// The seed order `ord_1` of `shp_1` has three mugs of 50.00 AUD (`lin_1`) and a lamp of 20.00 AUD (`lin_2`). The
/// default refund limit of an agent is 100.00.
void runCreateRefundSuite(String name, Future<RefundShopUnderTest> Function() build) {
  group('CreateRefund on $name', () {
    late RefundShopUnderTest shop;

    setUp(() async => shop = await build());

    Future<MkResponse> send(MkRequest request, StaffUser as) async {
      final app = buildShopApp(
        shop.root,
        auth: MkAuthenticator<ShopDeps>.as(as, scopes: {'refunds:write'}),
        observability: Observability(logs: LogPolicy.json(write: (_) {})),
      ).valueOrNull!;
      final handled = await app.handle(request.toRaw(codecs: app.codecs).valueOrNull!);
      // These tests call `App.handle`, so record the issue coverage as the strict `MkApp` does.
      IssueCoverage.shared.record(handled, app.routes);
      await handled.afterResponse?.call();
      return MkResponse.read(handled, codecs: app.codecs);
    }

    Future<MkResponse> refund(
      Object? scope, {
      StaffUser? as,
      String shopId = 'shp_1',
      String orderId = 'ord_1',
      String reason = 'damaged',
      String? note,
      String? ifMatch = '"ord_1.1"',
      String? key = _key,
    }) {
      var request = MkRequest.post(
        '/shops/$shopId/orders/$orderId/refunds',
        data: {'scope': scope, 'reason': reason, 'note': ?note},
      );
      if (key != null) request = request.idempotencyKey(key);
      if (ifMatch != null) request = request.header('if-match', ifMatch);
      return send(request, as ?? staffIn(shopId, ShopRole.supportAgent));
    }

    Future<void> nothingWritten() async {
      expect(await shop.orderVersion('ord_1'), 1);
      expect(await shop.refundCount(), 0);
      expect(await shop.outbox(), isEmpty);
    }

    group('role matrix', () {
      for (final (role, scope, status) in [
        (ShopRole.viewer, _lines([('lin_1', 1)]), 403),
        (ShopRole.supportAgent, _lines([('lin_1', 1)]), 201),
        (ShopRole.supportSupervisor, _full, 201),
        (ShopRole.manager, _full, 201),
        (ShopRole.owner, _full, 201),
      ]) {
        test('${role.name} gives $status', () async {
          expect(await refund(scope, as: staffIn('shp_1', role)), hasStatus(status));
          expect(await shop.refundCount(), status == 201 ? 1 : 0);
        });
      }

      test('a suspended membership gives 403', () async {
        final res = await refund(_full, as: staffIn('shp_1', ShopRole.owner, suspended: true));
        expect(
          res,
          allOf(hasStatus(403), hasIssue(code: 'cadence.forbidden', params: {'reason': 'membership_suspended'})),
        );
      });
    });

    test('a user who is not a member gets 404, and does not learn the plan of the shop', () async {
      final res = await refund(_full, shopId: 'shp_2', orderId: 'ord_3', as: staffIn('shp_1', ShopRole.owner));
      expect(
        res,
        allOf(hasStatus(404), hasIssue(code: 'cadence.not_found', params: {'resource': 'shop', 'id': 'shp_2'})),
      );
      expect(res.trace, haltedAt(Node.isForbidden));
    });

    test('a member of a shop whose plan has no refunds gets 402', () async {
      final res = await refund(_full, shopId: 'shp_2', orderId: 'ord_3', as: staffIn('shp_2', ShopRole.owner));
      expect(res, allOf(hasStatus(402), hasIssue(code: 'cadence.payment_required')));
    });

    test('an order of an other shop gives 404, and an own order gives 403', () async {
      expect(await refund(_full, orderId: 'ord_3', ifMatch: '"ord_3.1"'), hasStatus(404));
      final own = await refund(
        _lines([('lin_1', 1)]),
        orderId: 'ord_2',
        ifMatch: '"ord_2.1"',
        as: staffIn('shp_1', ShopRole.supportAgent, id: 'usr_customer'),
      );
      expect(own, allOf(hasStatus(403), hasIssue(code: 'shop.self_refund_forbidden')));
    });

    test('an auto-approved refund gives 201, and commits the order, the refund and RefundRequested', () async {
      final res = await refund(_lines([('lin_1', 2)]));
      expect(res, allOf(hasStatus(201), hasContract(OutgoingRefund.contract), hasHeader('etag', ['"rfd_1.1"'])));
      expect(res.data, containsPair('total', {'amount': '100.00', 'currency': 'AUD'}));
      expect(await shop.orderVersion('ord_1'), 2);
      expect(await shop.outbox(), [('RefundRequested', 'pending')]);
    });

    test('an agent over the limit gets 202 with the approval, and RefundApprovalRequested', () async {
      final res = await refund(_full);
      expect(res, allOf(hasStatus(202), hasHeader('location', [startsWith('/shops/shp_1/refunds/')])));
      expect(
        res.data,
        containsPair('approval', {
          'reasons': ['overLimit'],
          'requiredPermission': 'refunds.approve',
        }),
      );
      expect(await shop.outbox(), [('RefundApprovalRequested', 'pending')]);
    });

    test('after 90 days an agent needs an approval, and after 365 days the order is not refundable', () async {
      shop.clock.advance(const Duration(days: 84));
      final late = await refund(_lines([('lin_1', 1)]));
      expect(late, hasStatus(202));
      expect(late.data, containsPair('approval', containsPair('reasons', ['outsideWindow'])));
      shop.clock.advance(const Duration(days: 300));
      final expired = await refund(_lines([('lin_1', 1)]), ifMatch: '"ord_1.2"', key: 'k2-0123456789abcdef');
      expect(expired, allOf(hasStatus(409), hasIssue(code: 'shop.refund_window_expired')));
    });

    test('every bad line comes back in one response, the 400 wins over the 409, and nothing is written', () async {
      final res = await refund(_lines([('lin_1', 4), ('lin_9', 1), ('lin_2', 1)]));
      expect(res, hasStatus(400));
      expect(
        res.issues,
        hasOnlyIssues([
          hasIssue(code: 'shop.refund_quantity_exceeded', pointer: '/body/scope/lines/0/quantity'),
          hasIssue(code: 'shop.unknown_order_line', pointer: '/body/scope/lines/1/lineId'),
        ]),
      );
      await nothingWritten();
    });

    test('an amount must have the currency of the order, and must be refundable', () async {
      Map<String, Object?> amount(String value, String currency) => {
        'type': 'amount',
        'amount': {'amount': value, 'currency': currency},
      };
      expect(
        await refund(amount('10.00', 'EUR')),
        allOf(hasStatus(400), hasIssue(code: 'shop.currency_mismatch', pointer: '/body/scope/amount/currency')),
      );
      expect(
        await refund(amount('170.01', 'AUD'), key: 'k2-0123456789abcdef'),
        allOf(hasStatus(409), hasIssue(code: 'shop.refund_amount_exceeded', pointer: '/body/scope/amount/amount')),
      );
      await nothingWritten();
    });

    test('the reason other needs a note', () async {
      final res = await refund(_full, reason: 'other');
      expect(res, allOf(hasStatus(422), hasIssue(code: 'cadence.required', pointer: '/body/note')));
      expect(await refund(_lines([('lin_1', 1)]), reason: 'other', note: 'Lost in the post'), hasStatus(201));
    });

    test('If-Match is required (428), a stale ETag gives 412, and an Idempotency-Key is required (422)', () async {
      expect(await refund(_full, ifMatch: null), hasStatus(428));
      expect(await refund(_full, ifMatch: '"ord_1.7"'), hasStatus(412));
      expect(await refund(_full, key: null), hasStatus(422));
      await nothingWritten();
    });

    test('a retry with the same key replays the response; an other body gives 422', () async {
      final first = await refund(_lines([('lin_1', 1)]));
      final retry = await refund(_lines([('lin_1', 1)]));
      expect(retry, allOf(hasStatus(201), hasHeader('idempotent-replayed', ['true']), hasNoEffects));
      expect(retry.data, first.data);
      expect(await refund(_lines([('lin_1', 1)]), reason: 'lateDelivery'), hasStatus(422));
      expect(await shop.refundCount(), 1);
      expect(await shop.outbox(), hasLength(1));
    });

    test('two refunds of one version at the same time give one 201 and one 412', () async {
      final results = await Future.wait([
        refund(_lines([('lin_1', 1)])),
        refund(_lines([('lin_2', 1)]), key: 'k2-0123456789abcdef'),
      ]);
      expect([for (final res in results) res.status]..sort(), [201, 412]);
      expect(await shop.orderVersion('ord_1'), 2);
      expect(await shop.refundCount(), 1);
    });
  });
}
