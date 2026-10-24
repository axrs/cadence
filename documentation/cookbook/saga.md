# A saga across two effects

Charge a card and reserve the items of an order in two other systems, with no transaction across them. If the
second step fails for good, give the money of the first step back. This page describes cadence 0.1, a pre-release.
The code is in [`examples/cookbook/saga`](../../examples/cookbook/saga).

## The problem

An order needs two calls to two other systems: the payment gateway and the warehouse. One transaction cannot hold
both. A call can time out, and a retry must not charge the card two times. If the card paid but the items are not
there, the customer must get the money back. The client must not wait for all of it.

## The solution

A saga is a sequence of steps. Each step is a job, and each job records the next step:

| Step | Job | If it passes | If it fails for good |
|---|---|---|---|
| 1 | `ChargeCard` | The order is `charged`. Record step 2 | The card is declined: the order is `rejected` |
| 2 | `ReserveItems` | The order is `confirmed` | The items are not there: the order is `refunding`. Record the compensation |
| Compensation | `RefundCharge` | The order is `cancelled` | — |

- The request keeps the order as `pending`, records step 1, and gives `202` with a `Location` to the order.
- A failure that can pass, for example a timeout, is a `Fail`. The runner retries the step with a backoff.
- A failure for good, for example a declined card, is not a `Fail`: the step changes the state of the order and
  gives `JobOutcome.done`.
- Each step gives the id of its job to the other system as the idempotency key. The id does not change across the
  attempts of a job, so a retry does not charge two times.
- Each step reads the state of the order first. A step that runs again after it passed does nothing.

## The code

The two other systems, with an idempotency key on each call:

<!-- sample: ../../examples/cookbook/saga/lib/systems.dart#systems -->
```dart
/// The result of a charge: a charge id, or a decline.
sealed class ChargeResult {
  const ChargeResult();
}

/// The card paid. [chargeId] is the id of the charge in the gateway.
final class Charged extends ChargeResult {
  /// Makes the result.
  const Charged(this.chargeId);

  /// The id of the charge.
  final String chargeId;
}

/// The bank declined the card. A retry does not change the answer.
final class Declined extends ChargeResult {
  /// Makes the result.
  const Declined(this.reason);

  /// The reason of the bank.
  final String reason;
}

/// The payment gateway. Each call takes an idempotency `key`, so a retry does not charge two times.
abstract interface class PaymentGateway {
  /// Charges `amountCents` for the order. A `Fail` is a failure that can pass, for example a timeout.
  Future<Checked<ChargeResult>> charge(String orderId, int amountCents, {required String key});

  /// Gives the money of the charge `chargeId` back. A `Fail` is a failure that can pass.
  Future<Checked<void>> refund(String chargeId, {required String key});
}

/// The warehouse. Each call takes an idempotency `key`.
abstract interface class Warehouse {
  /// Reserves `quantity` items of `sku`. Gives `false` if there are not enough items. A `Fail` is a failure that
  /// can pass.
  Future<Checked<bool>> reserve(String sku, int quantity, {required String key});
}
```

The request records step 1:

<!-- sample: ../../examples/cookbook/saga/lib/orders.dart#place -->
```dart
/// Keeps the order as `pending`, and records the first step of the saga as a job.
final class PlaceOrderHandler extends ActionHandler<IncomingPlaceOrder> {
  /// Makes the handler.
  const PlaceOrderHandler(this.root);

  /// The root of the app.
  final OrdersRoot root;

  @override
  Future<Reply> handle(IncomingPlaceOrder incoming, RequestContext ctx) async {
    final order = Order(
      id: 'ord_${root.orders.length + 1}',
      owner: ctx.identity?.subject ?? '',
      sku: incoming.sku,
      quantity: incoming.quantity,
    );
    root.orders[order.id] = order;
    ctx.effects.enqueue(chargeCard, order.id);
    return Reply.accepted(payload: Order.contract.of(order), monitor: Uri.parse('/orders/${order.id}'));
  }
}
```

The steps and the compensation:

<!-- sample: ../../examples/cookbook/saga/lib/saga.dart#steps -->
```dart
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
```

The app has the jobs, a unit of work, an outbox, a job store and an idempotency store, as in
[a webhook that starts a job](webhook-to-job.md). `PlaceOrder` needs an idempotency key, so a client can send the
order again after a timeout, and the saga starts one time. The key belongs to the caller, so the endpoint needs
authentication.

## The tests

`app.jobs.runUntilSettled()` runs each step, also a step that a step records, and moves the clock through each
backoff:

<!-- sample: ../../examples/cookbook/saga/test/saga_test.dart#test -->
```dart
test('the happy path: the card pays, the items are reserved, the order is confirmed', () async {
  final order = await placeAndSettle(2);
  expect(order.state, OrderState.confirmed);
  expect((payments.charges.length, warehouse.stock['lamp']), (1, 0));
});

test('the compensation: the items are not there, so the saga gives the money back', () async {
  final order = await placeAndSettle(3);
  expect(order.state, OrderState.cancelled);
  expect(payments.refunds.values, [order.chargeId]);
  expect(warehouse.stock['lamp'], 2);
});
```

`MemoryPaymentGateway` can fail a number of calls, to test a retry:

<!-- sample: ../../examples/cookbook/saga/test/saga_test.dart#retry -->
```dart
test('a failure that can pass runs the step again, and the card pays one time', () async {
  payments.failures = 2;
  final order = await placeAndSettle(1);
  expect(order.state, OrderState.confirmed);
  expect(payments.charges, hasLength(1));
});
```

The recipe also tests a declined card, and that a client sees the state of the saga with `GET /orders/:orderId`.

## Variations

- **A step that never passes.** After the last retry, the job is a dead letter, and the order stays in its state,
  for example `charged`. Fix the cause, then send the job to its queue again. For the queues of an environment in
  `cadence.yaml`, `cadence job retry <jobId> --env <name>` does it.
- **One transaction for each step.** With `SqlUnitOfWork` of `cadence_sql`, the new state of the order and the job
  of the next step commit together, in the transaction of the attempt.
- **Tell the client.** Record an event effect when the saga ends, for example to send an email or a push message.

