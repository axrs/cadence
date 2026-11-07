import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cookbook_saga/app.dart';
import 'package:cookbook_saga/orders.dart';
import 'package:cookbook_saga/saga.dart';
import 'package:cookbook_saga/systems.dart';
import 'package:test/test.dart';

void main() {
  late MemoryPaymentGateway payments;
  late MemoryWarehouse warehouse;
  late OrdersRoot root;
  late MkApp<OrdersRoot> app;

  setUp(() {
    payments = MemoryPaymentGateway();
    warehouse = MemoryWarehouse({'lamp': 2});
    root = OrdersRoot(payments: payments, warehouse: warehouse);
    app = MkApp(
      routes: orderRoutes,
      dependencies: root,
      jobs: Jobs(registry: sagaJobs),
      authenticator: MkAuthenticator.as('usr_ana'),
    );
  });

  /// Places an order of [quantity] lamps, runs the saga to its end, and gives the order.
  Future<Order> placeAndSettle(int quantity) async {
    final placed = await app.send(
      MkRequest.post(
        '/orders',
        data: {'sku': 'lamp', 'quantity': quantity},
      ).header('idempotency-key', '5f0c8a2e-9b1d-4c3e-8f7a-00000000000$quantity'),
    );
    expect(placed, allOf(hasStatus(202), hasData(containsPair('state', 'pending'))));
    await app.jobs.runUntilSettled();
    return root.orders.values.single;
  }

  // #docregion test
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
  // #enddocregion test

  test('a declined card ends the saga, and reserves no items', () async {
    payments.decline = true;
    final order = await placeAndSettle(1);
    expect(order.state, OrderState.rejected);
    expect(warehouse.stock['lamp'], 2);
  });

  // #docregion retry
  test('a failure that can pass runs the step again, and the card pays one time', () async {
    payments.failures = 2;
    final order = await placeAndSettle(1);
    expect(order.state, OrderState.confirmed);
    expect(payments.charges, hasLength(1));
  });
  // #enddocregion retry

  test('the client sees the state of the saga', () async {
    final order = await placeAndSettle(1);
    expect(await app.send(MkRequest.get('/orders/${order.id}')), hasData(containsPair('state', 'confirmed')));
    expect(await app.send(MkRequest.get('/orders/ord_9')), hasProblem(status: 404));
    expect(order.owner, 'usr_ana');
  });

  test('the app builds with the jobs and their stores', () {
    expect(buildOrdersApp(toolingRoot()).valueOrNull, isNotNull);
  });
}
