/// The steps of the saga: charge the card, reserve the items, and give the money back if the items are not there.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'orders.dart';
import 'systems.dart';

/// The input of each step: the id of the order. The step reads the order from the store.
const orderRef = Contract<String>(name: 'IncomingOrderRef', schema: ObjectRule(_readRef), toData: _refData);

Checked<String> _readRef(ObjectReader f) {
  final id = f.required('orderId', const TextRule(minLength: 1));
  return f.build(() => id());
}

Object? _refData(String orderId) => {'orderId': orderId};

/// The retries of each step: a failure that can pass, for example a timeout, runs the step again.
const _retry = RetryPolicy(
  maxAttempts: 6,
  backoff: Backoff.exponential(first: Duration(seconds: 5), max: Duration(minutes: 5)),
);

// #docregion steps
/// Step 1: charge the card. If the card paid, record step 2.
const chargeCard = Job<String, OrdersRoot>(
  name: 'ChargeCard',
  incoming: orderRef,
  create: ChargeCardHandler.new,
  retry: _retry,
);

/// Step 2: reserve the items. If they are not there, record the compensation of step 1.
const reserveItems = Job<String, OrdersRoot>(
  name: 'ReserveItems',
  incoming: orderRef,
  create: ReserveItemsHandler.new,
  retry: _retry,
);

/// The compensation of step 1: give the money back.
const refundCharge = Job<String, OrdersRoot>(
  name: 'RefundCharge',
  incoming: orderRef,
  create: RefundChargeHandler.new,
  retry: _retry,
);

/// Charges the card of the order. The id of the job is the idempotency key of the gateway.
final class ChargeCardHandler extends JobHandler<String> {
  /// Makes the handler.
  ChargeCardHandler(this.root);

  /// The root of the app.
  final OrdersRoot root;

  @override
  Future<Checked<JobOutcome>> run(String orderId, JobContext ctx) async {
    final order = root.orders[orderId];
    if (order == null || order.state != OrderState.pending) return const Pass(JobOutcome.done(note: 'not pending'));
    final charged = await root.payments.charge(order.id, order.amountCents, key: ctx.jobId);
    return charged.map(
      (result) => switch (result) {
        Charged(:final chargeId) => _charged(order, chargeId, ctx),
        Declined(:final reason) => _declined(order, reason),
      },
    );
  }

  JobOutcome _charged(Order order, String chargeId, JobContext ctx) {
    order
      ..state = OrderState.charged
      ..chargeId = chargeId;
    ctx.effects.enqueue(reserveItems, order.id);
    return const JobOutcome.done();
  }

  JobOutcome _declined(Order order, String reason) {
    order.state = OrderState.rejected;
    return JobOutcome.done(note: 'declined: $reason');
  }
}

/// Reserves the items of the order. If they are not there, the order needs its money back.
final class ReserveItemsHandler extends JobHandler<String> {
  /// Makes the handler.
  ReserveItemsHandler(this.root);

  /// The root of the app.
  final OrdersRoot root;

  @override
  Future<Checked<JobOutcome>> run(String orderId, JobContext ctx) async {
    final order = root.orders[orderId];
    if (order == null || order.state != OrderState.charged) return const Pass(JobOutcome.done(note: 'not charged'));
    final reserved = await root.warehouse.reserve(order.sku, order.quantity, key: ctx.jobId);
    return reserved.map((ok) {
      if (ok) {
        order.state = OrderState.confirmed;
        return const JobOutcome.done();
      }
      order.state = OrderState.refunding;
      ctx.effects.enqueue(refundCharge, order.id);
      return const JobOutcome.done(note: 'out of stock: refund');
    });
  }
}

/// Gives the money of the order back.
final class RefundChargeHandler extends JobHandler<String> {
  /// Makes the handler.
  RefundChargeHandler(this.root);

  /// The root of the app.
  final OrdersRoot root;

  @override
  Future<Checked<JobOutcome>> run(String orderId, JobContext ctx) async {
    final order = root.orders[orderId];
    final chargeId = order?.chargeId;
    if (order == null || chargeId == null || order.state != OrderState.refunding) {
      return const Pass(JobOutcome.done(note: 'nothing to refund'));
    }
    final refunded = await root.payments.refund(chargeId, key: ctx.jobId);
    return refunded.map((_) {
      order.state = OrderState.cancelled;
      return const JobOutcome.done();
    });
  }
}
// #enddocregion steps

/// The jobs of the saga.
final sagaJobs = JobRegistry([chargeCard, reserveItems, refundCharge]);
