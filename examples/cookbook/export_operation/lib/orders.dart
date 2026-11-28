/// The orders, the export of the orders of a month as a long-running operation, and the endpoints.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart' show FakeJobStore, FakeOutboxStore;

// #docregion declarations
/// The rule, the job and the endpoints of the export of the orders.
abstract final class Orders {
  /// The rule of a month, for example `2026-11`.
  static const month = Described(
    TextRule(minLength: 7, maxLength: 7, pattern: r'^\d{4}-\d{2}$', patternName: 'month'),
    'The month, for example 2026-11.',
  );

  /// Makes the export of the orders of a month. The input is the month, for example `2026-11`.
  static const exportOrders = Job<String, OrdersRoot>(
    name: 'ExportOrders',
    incoming: Contract<String>(name: 'IncomingExportMonth', schema: month, toData: _same),
    create: ExportOrdersHandler.new,
    timeout: Duration(minutes: 15),
  );

  /// `POST /order-exports`: starts the export of a month, and answers `202` with the status of the operation.
  static const startOrderExport = Endpoint.post(
    '/order-exports',
    name: 'StartOrderExport',
    incoming: RequestContract(
      name: 'IncomingStartOrderExport',
      read: _readStart,
      body: .required,
      toRequest: _startParts,
    ),
    authentication: .none,
    idempotency: Idempotency.notApplicable(reason: 'a second export of the month replaces the first'),
    description: 'Start the export of the orders of a month.',
    responses: {202: ResponseSpec.of(OperationStatus.contract)},
  );

  /// `GET /order-exports/:exportId`: the export, at the location of a succeeded operation.
  static const getOrderExport = Endpoint.get(
    '/order-exports/:exportId',
    name: 'GetOrderExport',
    incoming: RequestContract(name: 'IncomingGetOrderExport', read: _readExportId, toRequest: _exportParts),
    authentication: .none,
    description: 'Get the export of the orders of a month.',
    responses: {200: ResponseSpec.of(OrderExport.contract)},
    issues: {NotFound.info},
  );
}
// #enddocregion declarations

/// One order.
final class Order {
  /// Makes the order.
  const Order({required this.id, required this.totalCents, required this.placedAt});

  /// The public id, for example `ord_1`.
  final String id;

  /// The total of the order, in cents.
  final int totalCents;

  /// The time of the order, in UTC.
  final DateTime placedAt;

  /// Gives the month of the order, for example `2026-11`.
  String get month => placedAt.toIso8601String().substring(0, 7);
}

/// The export of the orders of one month.
final class OrderExport {
  /// Makes the export.
  const OrderExport({required this.id, required this.month, required this.orderCount, required this.totalCents});

  /// The id, for example `orders-2026-11`. The month gives the id, so a second export replaces the first.
  final String id;

  /// The month, for example `2026-11`.
  final String month;

  /// The number of orders in the month.
  final int orderCount;

  /// The total of the orders of the month, in cents.
  final int totalCents;

  /// Gives the id of the export of the [month].
  static String idOf(String month) => 'orders-$month';

  /// The contract of an export in a response.
  static const contract = Contract<OrderExport>(name: 'OrderExport', schema: ObjectRule(_read), toData: _toData);

  static Checked<OrderExport> _read(ObjectReader f) {
    final id = f.required('id', const Described(TextRule(), 'The id of the export.'));
    final month = f.required('month', const Described(TextRule(), 'The month, for example 2026-11.'));
    final count = f.required('order_count', const Described(Integer(min: 0), 'The number of orders.'));
    final total = f.required('total_cents', const Described(Integer(min: 0), 'The total of the orders, in cents.'));
    return f.build(
      () => OrderExport(id: id.value, month: month.value, orderCount: count.value, totalCents: total.value),
    );
  }

  static Map<String, Object?> _toData(OrderExport export) => {
    'id': export.id,
    'month': export.month,
    'order_count': export.orderCount,
    'total_cents': export.totalCents,
  };
}

/// The root of the recipe: the orders, the exports, and the stores of the jobs and the operations, in memory.
///
/// A real app keeps the stores in a database, for example `PgJobStore` and `PgOperationStore`. Then the HTTP
/// function and the job function on Lambda see the same operations.
final class OrdersRoot {
  /// Makes the root with the [orders].
  OrdersRoot({List<Order> orders = const []})
    : orders = [...orders],
      outbox = FakeOutboxStore(),
      jobs = FakeJobStore(),
      operations = InMemoryOperationStore();

  /// The orders.
  final List<Order> orders;

  /// The exports by id.
  final exports = <String, OrderExport>{};

  /// The outbox.
  final FakeOutboxStore outbox;

  /// The queue of the jobs.
  final FakeJobStore jobs;

  /// The operations.
  final InMemoryOperationStore operations;
}

// #docregion job
/// Adds the orders of the month into one export.
///
/// If the month has no orders, the job fails with `NotFound`. The engine does not retry this issue, so the
/// operation becomes `failed`, and its problem has the status `404`.
final class ExportOrdersHandler extends JobHandler<String> {
  /// Makes the handler.
  const ExportOrdersHandler(this.root);

  /// The root of the app.
  final OrdersRoot root;

  @override
  Future<Checked<JobOutcome>> run(String month, JobContext ctx) async {
    final orders = [
      for (final order in root.orders)
        if (order.month == month) order,
    ];
    if (orders.isEmpty) return Fail(Issues.single(NotFound('orders', id: month)));
    await ctx.progress(0.5, message: '${orders.length} orders read');
    final export = OrderExport(
      id: OrderExport.idOf(month),
      month: month,
      orderCount: orders.length,
      totalCents: orders.fold(0, (total, order) => total + order.totalCents),
    );
    root.exports[export.id] = export;
    return Pass(JobOutcome.done(location: Uri.parse('/order-exports/${export.id}')));
  }
}
// #enddocregion job

String _same(String value) => value;

Checked<String> _readStart(RequestReader r) {
  final body = r.body(const ObjectRule<({String month})>(_startBody));
  return r.build(() => body.value.month);
}

Checked<({String month})> _startBody(ObjectReader f) {
  final month = f.required('month', Orders.month);
  return f.build(() => (month: month.value));
}

ClientRequestParts _startParts(String month) => .new(body: {'month': month});

ClientRequestParts _exportParts(String id) => .new(path: {'exportId': id});

Checked<String> _readExportId(RequestReader r) {
  final id = r.path('exportId', const Described(TextRule(maxLength: 40), 'The id of the export.'));
  return r.build(() => id.value);
}

// #docregion start
/// Starts the operation. The job starts after the commit.
final class StartOrderExportHandler extends ActionHandler<String> {
  /// Makes the handler.
  const StartOrderExportHandler(this.root);

  /// The root of the app.
  final OrdersRoot root;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.operation(
    ctx.effects.startOperation(Orders.exportOrders, incoming),
    retryAfter: const Duration(seconds: 2),
  );
}
// #enddocregion start

/// Gives the export.
final class GetOrderExportHandler extends ActionHandler<String> {
  /// Makes the handler.
  const GetOrderExportHandler(this.root);

  /// The root of the app.
  final OrdersRoot root;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (root.exports[incoming]) {
    final export? => Reply.ok(OrderExport.contract.of(export)),
    null => Reply.fail(NotFound('export', id: incoming)),
  };
}
