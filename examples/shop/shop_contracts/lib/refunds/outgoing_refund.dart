/// The outgoing contract of a refund.
///
/// A refund is approved at once, or it waits for an approval. The field `approval` tells why it waits.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../products/outgoing_money.dart';
import 'create_refund.dart' show RefundReason, RefundRules;

part 'outgoing_refund.g.dart';

/// The state of a refund in a response.
enum OutgoingRefundStatus {
  /// The refund is approved, and the payment provider processes it.
  processing,

  /// The refund waits for the approval of a supervisor.
  pendingApproval,
}

/// Why a refund waits for an approval.
enum OutgoingApprovalReason {
  /// The total is more than the refund limit of the staff member.
  overLimit,

  /// The order was paid more than 90 days ago, and the staff member cannot refund it alone.
  outsideWindow,

  /// The order has an open chargeback.
  chargebackOpen,
}

/// A refund in a response.
final class OutgoingRefund {
  /// Makes the refund.
  const OutgoingRefund({
    required this.id,
    required this.orderId,
    required this.status,
    required this.total,
    required this.lines,
    required this.reason,
    required this.restock,
    required this.requestedBy,
    required this.approval,
    required this.createdAt,
  });

  /// The id of the refund, for example `rfd_1`.
  final String id;

  /// The id of the order.
  final String orderId;

  /// The state of the refund.
  final OutgoingRefundStatus status;

  /// The total of the refund.
  final OutgoingMoney total;

  /// The lines of the refund. A refund of a fixed amount has no lines.
  final List<OutgoingRefundLine> lines;

  /// Why the staff member asked for the refund.
  final RefundReason reason;

  /// Whether the goods go back into the stock.
  final bool restock;

  /// The id of the staff member who asked for the refund.
  final String requestedBy;

  /// Why the refund waits for an approval, or `null` if the refund is approved.
  final OutgoingApproval? approval;

  /// The time when the refund was made.
  final DateTime createdAt;

  /// The contract of a refund.
  static const contract = Contract<OutgoingRefund>(name: 'OutgoingRefund', schema: ObjectRule(_read), toData: _toData);

  /// Reads the refund from its Data, for example in a client or a test.
  static Checked<OutgoingRefund> _read(ObjectReader f) {
    final id = f.required(
      'id',
      const TextRule(maxLength: 44, pattern: r'^rfd_[A-Za-z0-9]{1,40}$', patternName: 'refund_id', examples: ['rfd_1']),
    );
    final orderId = f.required('orderId', RefundRules.orderId);
    final status = f.required('status', const Choice(OutgoingRefundStatus.values));
    final total = f.required('total', OutgoingMoney.contract.schema);
    final lines = f.required('lines', Many(OutgoingRefundLine.contract.schema, maxItems: 100));
    final reason = f.required('reason', const Choice(RefundReason.values));
    final restock = f.required('restock', const Flag());
    final requestedBy = f.required('requestedBy', const TextRule(minLength: 1, maxLength: 100));
    final approval = f.nullable('approval', OutgoingApproval.contract.schema);
    final createdAt = f.required('createdAt', const Timestamp());
    return f.build(
      () => OutgoingRefund(
        id: id.value,
        orderId: orderId.value,
        status: status.value,
        total: total.value,
        lines: lines.value,
        reason: reason.value,
        restock: restock.value,
        requestedBy: requestedBy.value,
        approval: approval.value,
        createdAt: createdAt.value,
      ),
    );
  }

  /// Gives the Data of the refund. The codec of the response encodes it.
  static Object? _toData(OutgoingRefund r) => {
    'id': r.id,
    'orderId': r.orderId,
    'status': r.status.name,
    'total': OutgoingMoney.contract.toData(r.total),
    'lines': [for (final line in r.lines) OutgoingRefundLine.contract.toData(line)],
    'reason': r.reason.name,
    'restock': r.restock,
    'requestedBy': r.requestedBy,
    'approval': r.approval == null ? null : OutgoingApproval.contract.toData(r.approval!),
    'createdAt': DataTimestamp(r.createdAt),
  };
}

/// A line of a refund in a response.
@OutgoingContract(name: 'OutgoingRefundLine')
final class OutgoingRefundLine {
  /// Makes the line.
  const OutgoingRefundLine({required this.lineId, required this.quantity, required this.amount});

  /// The id of the line of the order.
  @Rule(RefundRules.lineId)
  final String lineId;

  /// The quantity that the refund includes.
  @Rule(Integer(min: 1))
  final int quantity;

  /// The amount of the line in the refund.
  final OutgoingMoney amount;

  /// The contract of a line.
  static const contract = _$OutgoingRefundLineContract;
}

/// Why a refund waits for an approval, and the permission that approves it.
@OutgoingContract(name: 'OutgoingApproval')
final class OutgoingApproval {
  /// Makes the approval.
  const OutgoingApproval({required this.reasons, required this.requiredPermission});

  /// The reasons, one or more.
  @Rule(Many(Choice(OutgoingApprovalReason.values), minItems: 1, unique: true))
  final List<OutgoingApprovalReason> reasons;

  /// The permission that a supervisor needs to approve the refund, for example `refunds.approve`.
  @Rule(TextRule(minLength: 1, maxLength: 100))
  final String requiredPermission;

  /// The contract of an approval.
  static const contract = _$OutgoingApprovalContract;
}
