/// Tests the contract and the issues of `CreateRefund` with no server.
///
/// The tests parse the path and the body directly, for each variant of the scope, and check the pointer of each
/// issue.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:test/test.dart';

/// Parses a `CreateRefund` request with the [body] and the [path].
Checked<IncomingCreateRefund> parse(Object? body, {Map<String, String>? path}) => IncomingCreateRefund.contract.parse(
  RequestParts(path: path ?? {'shopId': 'shp_1', 'orderId': 'ord_1'}, body: DecodedBody(body)),
);

/// The code and the pointer of each issue of the [body].
List<(String, String?)> issues(Object? body, {Map<String, String>? path}) => [
  for (final issue in parse(body, path: path).issuesOrNull ?? const <Issue>[]) (issue.code, issue.pointer),
];

void main() {
  group('IncomingCreateRefund', () {
    test('toRequest gives a path and a body that parse to the same values, for each scope', () {
      for (final scope in const <RefundScope>[
        FullRefund(),
        LinesRefund([IncomingRefundLine(lineId: 'lin_1', quantity: 2)]),
        AmountRefund(IncomingMoney(amount: '5.00', currency: 'AUD')),
      ]) {
        final request = IncomingCreateRefund(
          shopId: 'shp_1',
          orderId: 'ord_7',
          body: IncomingRefundBody(scope: scope, reason: RefundReason.other, note: 'Lost', restock: false),
        );
        final parts = IncomingCreateRefund.contract.toRequest!(request);
        final parsed = parse(parts.body, path: parts.path).valueOrNull!;
        expect((parsed.shopId, parsed.orderId), ('shp_1', 'ord_7'));
        expect(parsed.body.toData(), request.body.toData());
      }
    });

    test('restock is true by default, and the note is optional', () {
      final parsed = parse({
        'scope': {'type': 'full'},
        'reason': 'damaged',
      }).valueOrNull!;
      expect(parsed.body.scope, isA<FullRefund>());
      expect((parsed.body.note, parsed.body.restock), (null, true));
    });

    test('the reason other needs a note at /body/note', () {
      expect(
        issues({
          'scope': {'type': 'full'},
          'reason': 'other',
        }),
        [('cadence.required', '/body/note')],
      );
    });

    test('the scope must have a known type, and the issues of a variant point into the scope', () {
      expect(issues({'scope': <String, Object?>{}, 'reason': 'damaged'}), [('cadence.required', '/body/scope/type')]);
      expect(
        issues({
          'scope': {'type': 'some'},
          'reason': 'damaged',
        }),
        [('cadence.not_one_of', '/body/scope/type')],
      );
      expect(
        issues({
          'scope': {
            'type': 'lines',
            'lines': [
              {'lineId': 'x', 'quantity': 0},
              {'lineId': 'lin_2', 'quantity': 1},
              {'lineId': 'lin_3'},
            ],
          },
          'reason': 'damaged',
        }),
        [
          ('cadence.invalid_format', '/body/scope/lines/0/lineId'),
          ('cadence.too_small', '/body/scope/lines/0/quantity'),
          ('cadence.required', '/body/scope/lines/2/quantity'),
        ],
        reason: 'the contract reports each bad line',
      );
      expect(
        issues({
          'scope': {'type': 'lines', 'lines': <Object?>[]},
          'reason': 'damaged',
        }),
        [('cadence.too_small', '/body/scope/lines')],
      );
    });

    test('the ids of the path must have their prefix', () {
      expect(
        issues(
          {
            'scope': {'type': 'full'},
            'reason': 'damaged',
          },
          path: {'shopId': 'shop', 'orderId': 'ord_1'},
        ),
        [('cadence.invalid_format', '/path/shopId')],
      );
    });
  });

  test('the domain kinds have their codes, their statuses and their params', () {
    final paidAt = DateTime.utc(2025, 12, 1);
    final kinds = <DomainIssue>[
      const SelfRefundForbidden(),
      const OrderNotRefundable('cancelled'),
      RefundWindowExpired(paidAt, 365),
      const UnknownOrderLine('lin_9'),
      const RefundQuantityExceeded(2),
      const RefundAmountExceeded(IncomingMoney(amount: '10.00', currency: 'AUD')),
      const CurrencyMismatch('AUD'),
    ];
    expect(
      [for (final kind in kinds) '${kind.code} ${kind.status}'],
      [
        'shop.self_refund_forbidden 403',
        'shop.order_not_refundable 409',
        'shop.refund_window_expired 409',
        'shop.unknown_order_line 400',
        'shop.refund_quantity_exceeded 409',
        'shop.refund_amount_exceeded 409',
        'shop.currency_mismatch 400',
      ],
    );
    expect(
      [for (final kind in kinds) kind.params],
      [
        isEmpty,
        {'status': 'cancelled'},
        {'paidAt': DataTimestamp(paidAt), 'days': 365},
        {'lineId': 'lin_9'},
        {'refundable': 2},
        {
          'refundable': {'amount': '10.00', 'currency': 'AUD'},
        },
        {'expected': 'AUD'},
      ],
    );
  });

  test('OutgoingRefund keeps each field through its data', () {
    final refund = OutgoingRefund(
      id: 'rfd_1',
      orderId: 'ord_1',
      status: OutgoingRefundStatus.pendingApproval,
      total: const OutgoingMoney(amount: '150.00', currency: 'AUD'),
      lines: const [
        OutgoingRefundLine(
          lineId: 'lin_1',
          quantity: 3,
          amount: OutgoingMoney(amount: '150.00', currency: 'AUD'),
        ),
      ],
      reason: RefundReason.damaged,
      restock: true,
      requestedBy: 'usr_agent',
      approval: const OutgoingApproval(
        reasons: [OutgoingApprovalReason.overLimit, OutgoingApprovalReason.chargebackOpen],
        requiredPermission: 'refunds.approve',
      ),
      createdAt: DateTime.utc(2026, 12, 8, 10),
    );
    final data = OutgoingRefund.contract.toData(refund);
    final back = OutgoingRefund.contract.schema.parse(data).valueOrNull!;
    expect(OutgoingRefund.contract.toData(back), data);
    expect((data! as Map<String, Object?>)['approval'], {
      'reasons': ['overLimit', 'chargebackOpen'],
      'requiredPermission': 'refunds.approve',
    });
  });

  test('createRefund needs If-Match, an Idempotency-Key and the scope refunds:write', () {
    expect(createRefund.preconditions, Preconditions.ifMatchRequired);
    expect(createRefund.idempotency, const Idempotency.required());
    expect(createRefund.access.scopes, {'refunds:write'});
    expect(createRefund.access.feature, 'refunds_api');
    expect(createRefund.pathParameters, ['shopId', 'orderId']);
  });
}
