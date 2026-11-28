/// The orders of the recipe: the root, the order, and the endpoints `PlaceOrder` and `GetOrder`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart' show FakeIdempotencyStore, FakeJobStore, FakeOutboxStore;

import 'saga.dart';
import 'systems.dart';

/// The state of an order. The saga moves it from [pending] to [confirmed], [rejected] or [cancelled].
enum OrderState {
  /// The order waits for its payment.
  pending,

  /// The card paid. The order waits for its items.
  charged,

  /// The card paid and the items are reserved. This is the end of the saga.
  confirmed,

  /// The bank declined the card. Nothing to give back.
  rejected,

  /// The items are not there. The saga gives the money back.
  refunding,

  /// The money is back. This is the end of the saga.
  cancelled,
}

/// An order.
final class Order {
  /// Makes the order.
  Order({
    required this.id,
    required this.owner,
    required this.sku,
    required this.quantity,
    this.state = OrderState.pending,
  });

  /// The public id, for example `ord_1`.
  final String id;

  /// The subject of the user who placed the order.
  final String owner;

  /// The SKU of the item.
  final String sku;

  /// The number of items.
  final int quantity;

  /// The price of the order: 10.00 for each item.
  int get amountCents => quantity * 1000;

  /// The state of the order.
  OrderState state;

  /// The id of the charge, after the payment.
  String? chargeId;

  /// The contract of an order in a response.
  static const contract = Contract<Order>(name: 'Order', schema: ObjectRule(_read), toData: _toData);

  static Checked<Order> _read(ObjectReader f) {
    final id = f.required('id', const Described(TextRule(), 'The public id of the order.'));
    final sku = f.required('sku', const Described(TextRule(), 'The SKU of the item.'));
    final quantity = f.required('quantity', const Described(Integer(min: 1), 'The number of items.'));
    final state = f.required('state', const Described(Choice(OrderState.values), 'The state of the saga.'));
    return f.build(() => Order(id: id.value, owner: '', sku: sku.value, quantity: quantity.value, state: state.value));
  }

  static Object? _toData(Order order) => {
    'id': order.id,
    'sku': order.sku,
    'quantity': order.quantity,
    'state': order.state.name,
  };
}

/// The root of the recipe: the orders, the two other systems and the stores, in memory.
final class OrdersRoot {
  /// Makes the root with the [payments] and the [warehouse].
  OrdersRoot({required this.payments, required this.warehouse})
    : idempotency = FakeIdempotencyStore(),
      outbox = FakeOutboxStore(),
      jobs = FakeJobStore();

  /// The orders by id.
  final orders = <String, Order>{};

  /// The payment gateway.
  final PaymentGateway payments;

  /// The warehouse.
  final Warehouse warehouse;

  /// The idempotency keys of `PlaceOrder`.
  final FakeIdempotencyStore idempotency;

  /// The outbox. The engine adds each job to it in the transaction of the request or of the job.
  final FakeOutboxStore outbox;

  /// The queue of the jobs.
  final FakeJobStore jobs;
}

/// A new order: a SKU and a number of items.
typedef IncomingPlaceOrder = ({String sku, int quantity});

Checked<IncomingPlaceOrder> _readPlace(RequestReader r) {
  final body = r.body(const ObjectRule<IncomingPlaceOrder>(_placeBody));
  return r.build(() => body.value);
}

Checked<IncomingPlaceOrder> _placeBody(ObjectReader f) {
  final sku = f.required('sku', const Described(TextRule(minLength: 1, maxLength: 40), 'The SKU of the item.'));
  final quantity = f.required('quantity', const Described(Integer(min: 1, max: 100), 'The number of items.'));
  return f.build(() => (sku: sku.value, quantity: quantity.value));
}

Checked<String> _readOrderId(RequestReader r) {
  final id = r.path('orderId', const Described(TextRule(maxLength: 40), 'The id of the order.'));
  return r.build(() => id.value);
}

/// `POST /orders`: places an order and starts the saga. The response is `202`, before the payment.
const placeOrder = Endpoint<IncomingPlaceOrder>.post(
  '/orders',
  name: 'PlaceOrder',
  incoming: RequestContract(name: 'IncomingPlaceOrder', read: _readPlace, body: .required),
  authentication: .required,
  idempotency: Idempotency.required(),
  description: 'Place an order. The payment and the reservation of the items come after the response.',
  responses: {202: ResponseSpec.of(Order.contract)},
);

/// `GET /orders/:orderId`: an order and the state of its saga.
const getOrder = Endpoint<String>.get(
  '/orders/:orderId',
  name: 'GetOrder',
  incoming: RequestContract(name: 'IncomingGetOrder', read: _readOrderId),
  authentication: .required,
  description: 'Get an order and the state of its saga.',
  responses: {200: ResponseSpec.of(Order.contract)},
  issues: {NotFound.info},
);

// #docregion place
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
// #enddocregion place

/// Gives an order of the caller. An order of an other user is `404`.
final class GetOrderHandler extends ActionHandler<String> {
  /// Makes the handler.
  const GetOrderHandler(this.root);

  /// The root of the app.
  final OrdersRoot root;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (root.orders[incoming]) {
    final order? when order.owner == ctx.identity?.subject => Reply.ok(Order.contract.of(order)),
    _ => Reply.fail(NotFound('order', id: incoming)),
  };
}
