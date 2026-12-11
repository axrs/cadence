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
List<(String, String?)> issues(Object? body, {Map<String, String>? path}) =>
    (parse(body, path: path).issuesOrNull ?? const <Issue>[]).map((issue) => (issue.code, issue.pointer)).toList();

/// A refund of one line that waits for an approval.
final _refund = OutgoingRefund(
  id: 'rfd_1',
  orderId: 'ord_1',
  status: .pendingApproval,
  total: const OutgoingMoney(amount: '150.00', currency: 'AUD'),
  lines: const [
    OutgoingRefundLine(
      lineId: 'lin_1',
      quantity: 3,
      amount: OutgoingMoney(amount: '150.00', currency: 'AUD'),
    ),
  ],
  reason: .damaged,
  restock: true,
  requestedBy: 'usr_agent',
  approval: const OutgoingApproval(
    reasons: [.overLimit, .chargebackOpen],
    requiredPermission: 'refunds.approve',
  ),
  createdAt: DateTime.utc(2026, 12, 8, 10),
);

void main() {
  group('IncomingCreateRefund', () {
    for (final scope in const <RefundScope>[
      FullRefund(),
      LinesRefund([IncomingRefundLine(lineId: 'lin_1', quantity: 2)]),
      AmountRefund(IncomingMoney(amount: '5.00', currency: 'AUD')),
    ]) {
      test('toRequest gives a path and a body that parse to the same values, for ${scope.runtimeType}', () {
        final request = IncomingCreateRefund(
          shopId: 'shp_1',
          orderId: 'ord_7',
          body: IncomingRefundBody(scope: scope, reason: .other, note: 'Lost', restock: false),
        );
        final parts = IncomingCreateRefund.contract.toRequest!(request);
        final parsed = parse(parts.body, path: parts.path).valueOrNull!;
        expect((parsed.shopId, parsed.orderId), ('shp_1', 'ord_7'));
        expect(parsed.body.toData(), request.body.toData());
      });
    }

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

    for (final (name, scope, found) in <(String, Map<String, Object?>, List<(String, String)>)>[
      ('no type', <String, Object?>{}, [('cadence.required', '/body/scope/type')]),
      ('an unknown type', {'type': 'some'}, [('cadence.not_one_of', '/body/scope/type')]),
      (
        'bad lines',
        {
          'type': 'lines',
          'lines': [
            {'lineId': 'x', 'quantity': 0},
            {'lineId': 'lin_2', 'quantity': 1},
            {'lineId': 'lin_3'},
          ],
        },
        [
          ('cadence.invalid_format', '/body/scope/lines/0/lineId'),
          ('cadence.too_small', '/body/scope/lines/0/quantity'),
          ('cadence.required', '/body/scope/lines/2/quantity'),
        ],
      ),
      ('no lines', {'type': 'lines', 'lines': <Object?>[]}, [('cadence.too_small', '/body/scope/lines')]),
    ]) {
      test('a scope with $name gives each issue, with a pointer into the scope', () {
        expect(issues({'scope': scope, 'reason': 'damaged'}), found);
      });
    }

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

  final paidAt = DateTime.utc(2025, 12, 1);
  for (final (kind, status, params) in <(DomainIssue, int, Map<String, Object?>)>[
    (const SelfRefundForbidden(), 403, const {}),
    (const OrderNotRefundable('cancelled'), 409, const {'status': 'cancelled'}),
    (RefundWindowExpired(paidAt, 365), 409, {'paidAt': DataTimestamp(paidAt), 'days': 365}),
    (const UnknownOrderLine('lin_9'), 400, const {'lineId': 'lin_9'}),
    (const RefundQuantityExceeded(2), 409, const {'refundable': 2}),
    (
      const RefundAmountExceeded(IncomingMoney(amount: '10.00', currency: 'AUD')),
      409,
      const {
        'refundable': {'amount': '10.00', 'currency': 'AUD'},
      },
    ),
    (const CurrencyMismatch('AUD'), 400, const {'expected': 'AUD'}),
  ]) {
    test('${kind.code} has the status $status and its params', () {
      expect(kind.status, status);
      expect(kind.params, params);
    });
  }

  group('OutgoingRefund', () {
    late Object? data;
    setUp(() => data = OutgoingRefund.contract.toData(_refund));

    test('keeps each field through its data', () {
      final back = OutgoingRefund.contract.schema.parse(data).valueOrNull!;
      expect(OutgoingRefund.contract.toData(back), data);
    });

    test('gives the approval with its reasons and its permission', () {
      expect((data! as Map<String, Object?>)['approval'], {
        'reasons': ['overLimit', 'chargebackOpen'],
        'requiredPermission': 'refunds.approve',
      });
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
