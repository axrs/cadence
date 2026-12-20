# An export as a long-running operation

Start the export of the orders of a month, answer at once, and let the client read the status until the export
is ready. The code is in
[`examples/cookbook/export_operation`](../../examples/cookbook/export_operation).

## The problem

A shop wants the total of the orders of each month. The export reads all the orders of the month, so it takes
longer than a request. The client must know when the export is ready, and must see a failure, for example a month
with no orders. The same app runs on one server and on AWS Lambda.

## The solution

- `POST /order-exports` with `{"month": "2026-11"}` starts the operation, and answers `202 Accepted` with the status,
  its URI in `Location`, and `Retry-After: 2`.
- After the commit, the job `ExportOrders` runs. It tells its progress, keeps the export, and gives the location
  `/order-exports/orders-2026-11`.
- `GET /operations/{id}` gives the status: `pending`, `running`, then `succeeded`, `failed` or `cancelled`.
- A month with no orders fails with `NotFound`. The engine does not retry it, so the operation becomes `failed`,
  with a problem that has the status `404`.
- On Lambda, one function serves the routes, and another function runs the jobs from SQS. The job runner writes
  the states of the operation in both cases.

## The code

The rule of the month, the job and the endpoints:

<!-- sample: ../../examples/cookbook/export_operation/lib/orders.dart#declarations -->
```dart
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
```

The job:

<!-- sample: ../../examples/cookbook/export_operation/lib/orders.dart#job -->
```dart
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
```

The handler that starts the operation:

<!-- sample: ../../examples/cookbook/export_operation/lib/orders.dart#start -->
```dart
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
```

The routes, with the status resource of `Operations`, and the app:

<!-- sample: ../../examples/cookbook/export_operation/lib/app.dart#app -->
```dart
/// The status resource of the operations: `GET` and `DELETE /operations/:operationId`.
final orderOperations = Operations<OrdersRoot>(store: (root) => root.operations, cancellable: true);

/// The routes of the recipe.
final orderRoutes = <Route<Object?, OrdersRoot>>[
  const Route<String, OrdersRoot>.of(Orders.startOrderExport, StartOrderExportHandler.new),
  const Route<String, OrdersRoot>.of(Orders.getOrderExport, GetOrderExportHandler.new),
  ...orderOperations.routes,
];

/// The jobs of the recipe.
final orderJobs = JobRegistry([Orders.exportOrders]);

/// Builds the app from the [root]. The function does no I/O. The routes need no [auth].
Checked<SimpleApp<OrdersRoot>> buildOrdersApp(
  OrdersRoot root, {
  Authenticator<OrdersRoot>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build(
  routes: orderRoutes,
  root: root,
  work: ordersWork,
  effects: EffectHandling(outbox: (deps) => deps.outbox),
  jobs: Jobs(registry: orderJobs, store: (deps) => deps.jobs),
  operations: (deps) => deps.operations,
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
);
```

`bin/server.dart` serves the app with `serveShelf(jobs: true)`, so the job workers run in the same process.
`bin/lambda_http.dart` serves the routes on Lambda, and `bin/lambda_jobs.dart` runs the jobs with `serveJobs`.

## The tests

`expectOperation` runs the jobs of the app, reads the status at the `Location`, and checks the state:

<!-- sample: ../../examples/cookbook/export_operation/test/export_operation_test.dart#test -->
```dart
test('POST answers 202, the job runs, and the status gives the location of the export', () async {
  final started = await app.send(MkRequest.post('/order-exports', data: {'month': '2026-11'}));
  expect(started, hasStatus(202));
  expect(started.headers.first('retry-after'), '2');

  final status = await expectOperation(app, started);
  expect(status.location, Uri.parse('/order-exports/orders-2026-11'));
  expect(
    await app.send(MkRequest.get('/order-exports/orders-2026-11')),
    hasData(allOf(containsPair('order_count', 2), containsPair('total_cents', 34500))),
  );
});

test('a month with no orders gives the state failed, with the problem of the job', () async {
  final started = await app.send(MkRequest.post('/order-exports', data: {'month': '2025-01'}));
  final status = await expectOperation(app, started, state: OperationState.failed);
  expect(OperationStatus.toData(status)['problem'], containsPair('status', 404));
});
```

The recipe also tests the Dart client with `CadenceClient.waitFor`, and the Lambda functions: an API Gateway event
starts the operation, and an SQS batch runs the job.

## Variations

- **Stores in a database.** On Lambda, the two functions do not share memory. Use `PgJobStore` and
  `PgOperationStore` of `cadence_sql`, and a table for the exports. `cadence_aws` has no store of operations: to keep
  them in DynamoDB, implement `OperationStore`, and check it with `runOperationStoreConformance`.
- **A file to download.** Write the export to object storage, and give the URI of the file as the location.
- **Cancel.** The status resource has `cancellable: true`, so `DELETE /operations/{id}` cancels an export that is
  not finished.
- **Remove old operations.** Call `OperationStore.purge` in a scheduled job, for example with a retention of 7 days.

## See also

- [Long-running operations](../guides/long-running-operations.md).
- [Background jobs and schedules](../guides/jobs.md).
