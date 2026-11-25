/// The incoming contract, the endpoint and the issues of `CreateRefund`.
///
/// `CreateRefund` shows a body with variants (a sealed class and a `Union` rule), the rules of the domain, and an
/// approval that depends on the limit of the staff member. The handler is `CreateRefundHandler` in `shop_service`,
/// and the pure rules are in `shop_service/lib/refunds/refund_rules.dart`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../products/create_product.dart' show IncomingMoney;
import 'outgoing_refund.dart';

/// The rules of the ids and the texts of a refund.
abstract final class RefundRules {
  /// The id of a shop, for example `shp_1`.
  static const shopId = TextRule(
    maxLength: 44,
    pattern: r'^shp_[A-Za-z0-9]{1,40}$',
    patternName: 'shop_id',
    examples: ['shp_1'],
  );

  /// The id of an order, for example `ord_1`.
  static const orderId = TextRule(
    maxLength: 44,
    pattern: r'^ord_[A-Za-z0-9]{1,40}$',
    patternName: 'order_id',
    examples: ['ord_1'],
  );

  /// The id of a line of an order, for example `lin_1`.
  static const lineId = TextRule(
    maxLength: 44,
    pattern: r'^lin_[A-Za-z0-9]{1,40}$',
    patternName: 'line_id',
    examples: ['lin_1'],
  );

  /// The note of a refund.
  static const note = TextRule(minLength: 1, maxLength: 1000);
}

/// Why the staff member asks for the refund.
enum RefundReason {
  /// The goods arrived damaged.
  damaged,

  /// The goods are not as the shop described them.
  notAsDescribed,

  /// The delivery was late.
  lateDelivery,

  /// The customer does not want the goods.
  customerRemorse,

  /// The customer paid two times.
  duplicateCharge,

  /// An other reason. The body must have a `note`.
  other,
}

/// What the refund includes. The field `type` tells the variant.
sealed class RefundScope {
  /// Makes the scope. Only the variants of this file call it.
  const RefundScope();

  /// The rule of the scope: `full`, `lines` or `amount`.
  static const rule = Union<RefundScope>('type', {
    'full': ObjectRule<RefundScope>(_full),
    'lines': ObjectRule<RefundScope>(_lines),
    'amount': ObjectRule<RefundScope>(_amount),
  });

  /// Reads the variant `full`. It has no other fields.
  static Checked<RefundScope> _full(ObjectReader f) => f.build(() => const FullRefund());

  /// Reads the variant `lines`: 1 to 100 lines, each with a line id and a quantity. Two lines must not have the same
  /// line id.
  static Checked<RefundScope> _lines(ObjectReader f) {
    final lines = f.required(
      'lines',
      const Many(IncomingRefundLine.rule, minItems: 1, maxItems: 100, uniqueBy: 'lineId'),
    );
    return f.build(() => LinesRefund(lines.value));
  }

  /// Reads the variant `amount`: one amount of money.
  static Checked<RefundScope> _amount(ObjectReader f) {
    final amount = f.required('amount', IncomingMoney.rule);
    return f.build(() => AmountRefund(amount.value));
  }

  /// The data of this scope.
  Map<String, Object?> toData();
}

/// A refund of all that is still refundable.
final class FullRefund extends RefundScope {
  /// Makes the scope.
  const FullRefund();

  @override
  Map<String, Object?> toData() => {'type': 'full'};
}

/// A refund of a quantity of some lines.
final class LinesRefund extends RefundScope {
  /// Makes the scope with one to 100 [lines].
  const LinesRefund(this.lines);

  /// The lines and their quantities.
  final List<IncomingRefundLine> lines;

  @override
  Map<String, Object?> toData() => {
    'type': 'lines',
    'lines': [for (final line in lines) line.toData()],
  };
}

/// A refund of a fixed amount.
final class AmountRefund extends RefundScope {
  /// Makes the scope.
  const AmountRefund(this.amount);

  /// The amount, in the currency of the order.
  final IncomingMoney amount;

  @override
  Map<String, Object?> toData() => {'type': 'amount', 'amount': amount.toData()};
}

/// A line of a refund, for example `{"lineId": "lin_1", "quantity": 2}`.
final class IncomingRefundLine {
  /// Makes the line.
  const IncomingRefundLine({required this.lineId, required this.quantity});

  /// The id of the line of the order.
  final String lineId;

  /// The quantity to refund. It is 1 or more.
  final int quantity;

  /// The rule of a line.
  static const rule = ObjectRule<IncomingRefundLine>(_read);

  /// Reads the object from its Data. Each field that is not valid gives an issue at its pointer.
  static Checked<IncomingRefundLine> _read(ObjectReader f) {
    final lineId = f.required('lineId', RefundRules.lineId);
    final quantity = f.required('quantity', const Integer(min: 1));
    return f.build(() => IncomingRefundLine(lineId: lineId.value, quantity: quantity.value));
  }

  /// The data of this line.
  Map<String, Object?> toData() => {'lineId': lineId, 'quantity': quantity};
}

/// The body of a refund. If the [reason] is [RefundReason.other], the body must have a [note].
final class IncomingRefundBody {
  /// Makes the body.
  const IncomingRefundBody({required this.scope, required this.reason, this.note, this.restock = true});

  /// What the refund includes.
  final RefundScope scope;

  /// Why the staff member asks for the refund.
  final RefundReason reason;

  /// A note for people, or `null`.
  final String? note;

  /// Whether the goods go back into the stock. The default is `true`.
  final bool restock;

  /// The rule of the body.
  static const rule = ObjectRule<IncomingRefundBody>(_read);

  /// Reads the body. If the reason is `other` and the body has no note, gives an issue at `/body/note`.
  static Checked<IncomingRefundBody> _read(ObjectReader f) {
    final scope = f.required('scope', RefundScope.rule);
    final reason = f.required('reason', const Choice(RefundReason.values));
    final note = f.optional('note', RefundRules.note);
    final restock = f.withDefault('restock', const Flag(), true);
    f.check(
      () => reason.value == .other && note.value == null
          ? Fail(
              Issues.single(
                const Required(),
                at: const IssuePath([FieldKey('note')]),
                hint: const Expected('the reason for the refund'),
              ),
            )
          : Checked.ok,
      fields: ['reason', 'note'],
    );
    return f.build(
      () => IncomingRefundBody(scope: scope.value, reason: reason.value, note: note.value, restock: restock.value),
    );
  }

  /// The data of this body.
  Map<String, Object?> toData() => {
    'scope': scope.toData(),
    'reason': reason.name,
    'note': ?note,
    'restock': restock,
  };
}

/// A request to refund an order of a shop.
final class IncomingCreateRefund {
  /// Makes the request.
  const IncomingCreateRefund({required this.shopId, required this.orderId, required this.body});

  /// The id of the shop, from the path.
  final String shopId;

  /// The id of the order, from the path.
  final String orderId;

  /// The body.
  final IncomingRefundBody body;

  /// The contract of the request. The request must have a body. The engine reads the `Idempotency-Key` header.
  static const contract = RequestContract<IncomingCreateRefund>(
    name: 'IncomingCreateRefund',
    read: _read,
    toRequest: _toRequest,
    body: .required,
  );

  /// Reads the request: the ids of the path and the body. `build` gives each issue of the two parts together.
  static Checked<IncomingCreateRefund> _read(RequestReader r) {
    final shopId = r.path('shopId', RefundRules.shopId);
    final orderId = r.path('orderId', RefundRules.orderId);
    final body = r.body(IncomingRefundBody.rule);
    return r.build(() => IncomingCreateRefund(shopId: shopId.value, orderId: orderId.value, body: body.value));
  }

  /// Gives the parts of the request that a client sends for [v]. The test of the contract parses them again.
  static ClientRequestParts _toRequest(IncomingCreateRefund v) => ClientRequestParts(
    path: {'shopId': v.shopId, 'orderId': v.orderId},
    body: v.body.toData(),
  );
}

/// A staff member cannot refund an order that they placed.
final class SelfRefundForbidden extends DomainIssue {
  /// Makes the kind.
  const SelfRefundForbidden();

  /// The public description of this kind.
  static const info = IssueInfo<SelfRefundForbidden>('shop.self_refund_forbidden', status: 403);

  @override
  IssueInfo<SelfRefundForbidden> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

/// The state of the order does not permit a refund.
final class OrderNotRefundable extends DomainIssue {
  /// Makes the kind for the [orderStatus].
  const OrderNotRefundable(this.orderStatus);

  /// The public description of this kind.
  static const info = IssueInfo<OrderNotRefundable>('shop.order_not_refundable', status: 409);

  /// The state of the order, for example `cancelled`.
  final String orderStatus;

  @override
  IssueInfo<OrderNotRefundable> get descriptor => info;

  @override
  Map<String, Object?> get params => {'status': orderStatus};
}

/// The order was paid more than [days] days ago.
final class RefundWindowExpired extends DomainIssue {
  /// Makes the kind.
  const RefundWindowExpired(this.paidAt, this.days);

  /// The public description of this kind.
  static const info = IssueInfo<RefundWindowExpired>('shop.refund_window_expired', status: 409);

  /// The time of the payment.
  final DateTime paidAt;

  /// The number of days in which a refund is possible.
  final int days;

  @override
  IssueInfo<RefundWindowExpired> get descriptor => info;

  @override
  Map<String, Object?> get params => {'paidAt': DataTimestamp(paidAt), 'days': days};
}

/// The order has no line with the id.
final class UnknownOrderLine extends DomainIssue {
  /// Makes the kind for the [lineId].
  const UnknownOrderLine(this.lineId);

  /// The public description of this kind.
  static const info = IssueInfo<UnknownOrderLine>('shop.unknown_order_line', status: 400);

  /// The id that the request gave.
  final String lineId;

  @override
  IssueInfo<UnknownOrderLine> get descriptor => info;

  @override
  Map<String, Object?> get params => {'lineId': lineId};
}

/// The quantity is more than the quantity of the line that is still refundable.
final class RefundQuantityExceeded extends DomainIssue {
  /// Makes the kind.
  const RefundQuantityExceeded(this.refundable);

  /// The public description of this kind.
  static const info = IssueInfo<RefundQuantityExceeded>('shop.refund_quantity_exceeded', status: 409);

  /// The quantity that is still refundable.
  final int refundable;

  @override
  IssueInfo<RefundQuantityExceeded> get descriptor => info;

  @override
  Map<String, Object?> get params => {'refundable': refundable};
}

/// The amount is more than the amount of the order that is still refundable.
final class RefundAmountExceeded extends DomainIssue {
  /// Makes the kind.
  const RefundAmountExceeded(this.refundable);

  /// The public description of this kind.
  static const info = IssueInfo<RefundAmountExceeded>('shop.refund_amount_exceeded', status: 409);

  /// The amount that is still refundable.
  final IncomingMoney refundable;

  @override
  IssueInfo<RefundAmountExceeded> get descriptor => info;

  @override
  Map<String, Object?> get params => {'refundable': refundable.toData()};
}

/// The currency of the amount is not the currency of the order.
final class CurrencyMismatch extends DomainIssue {
  /// Makes the kind.
  const CurrencyMismatch(this.expected);

  /// The public description of this kind.
  static const info = IssueInfo<CurrencyMismatch>('shop.currency_mismatch', status: 400);

  /// The currency of the order.
  final String expected;

  @override
  IssueInfo<CurrencyMismatch> get descriptor => info;

  @override
  Map<String, Object?> get params => {'expected': expected};
}

/// `POST /shops/:shopId/orders/:orderId/refunds`: asks for a refund of an order.
///
/// The caller must be a member of the shop, with the scope `refunds:write` and the permission `refunds.create`.
/// For a caller who is not a member, the response is `404`, so the caller does not learn that the shop exists. The
/// plan of the shop must include the feature `refunds_api`. Else the response is `402`.
///
/// The request must have `If-Match` with the ETag of the order, and an `Idempotency-Key`. A `201` has a refund
/// that is in process. A `202` has a refund that waits for the approval of a supervisor.
const createRefund = Endpoint<IncomingCreateRefund>.post(
  '/shops/:shopId/orders/:orderId/refunds',
  name: 'CreateRefund',
  incoming: IncomingCreateRefund.contract,
  authentication: .required,
  access: Access(scopes: {'refunds:write'}, permissions: {'refunds.create'}, feature: 'refunds_api'),
  preconditions: .ifMatchRequired,
  idempotency: Idempotency.required(),
  description: 'Ask for a refund of an order.',
  responses: {
    201: ResponseSpec.of(OutgoingRefund.contract, headers: {'location', 'etag'}),
    202: ResponseSpec.of(OutgoingRefund.contract, headers: {'location'}),
    // The rules give all bad lines together. If a 400 issue is also there, the status is 400.
    400: ResponseSpec.problem(issues: {RefundQuantityExceeded.info}),
  },
  issues: {
    // A staff user who is not a member of the shop gets 404, so that the user does not learn that the shop exists.
    NotFound.info,
    UnknownOrderLine.info,
    CurrencyMismatch.info,
    Forbidden.info,
    SelfRefundForbidden.info,
    OrderNotRefundable.info,
    RefundWindowExpired.info,
    RefundQuantityExceeded.info,
    RefundAmountExceeded.info,
  },
);
