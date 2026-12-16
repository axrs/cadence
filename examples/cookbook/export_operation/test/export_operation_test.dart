import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:cadence_treble_test/cadence_treble_test.dart';
import 'package:cookbook_export_operation/app.dart';
import 'package:cookbook_export_operation/orders.dart';
import 'package:test/test.dart';
import 'package:treble/treble.dart' as treble;

/// The orders of the tests: two in November 2026.
final _orders = [
  Order(id: 'ord_1', totalCents: 4500, placedAt: DateTime.utc(2026, 11, 3)),
  Order(id: 'ord_2', totalCents: 30000, placedAt: DateTime.utc(2026, 11, 20)),
  Order(id: 'ord_3', totalCents: 1200, placedAt: DateTime.utc(2026, 12, 1)),
];

/// The event of API Gateway (HTTP API) for the request [method] [path], with a JSON [body].
Map<String, Object?> _gatewayEvent(String method, String path, {Object? body}) => {
  'version': '2.0',
  'routeKey': r'$default',
  'rawPath': path,
  'rawQueryString': '',
  'headers': {'accept': 'application/json', if (body != null) 'content-type': 'application/json'},
  'requestContext': {
    'http': {'method': method, 'path': path, 'protocol': 'HTTP/1.1', 'sourceIp': '192.0.2.1', 'userAgent': 'test'},
    'requestId': 'gw_1',
    'routeKey': r'$default',
    'stage': r'$default',
  },
  'body': ?(body == null ? null : jsonEncode(body)),
  'isBase64Encoded': false,
};

/// The SQS record that carries the [job] for the first time.
Map<String, Object?> _sqsRecordOf(QueuedJob job) => {
  'messageId': 'msg_${job.jobId}',
  'eventSource': 'aws:sqs',
  'body': SqsJobMessage.encode(job).valueOrNull,
  'attributes': {'ApproximateReceiveCount': '1'},
};

void main() {
  late OrdersRoot root;
  late MkApp<OrdersRoot> app;

  setUp(() {
    root = OrdersRoot(orders: _orders);
    app = MkApp(
      routes: orderRoutes,
      deps: root,
      jobs: Jobs(registry: orderJobs),
      operations: root.operations,
    );
  });

  // #docregion test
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
  // #enddocregion test

  test('the Dart client starts the export, waits for the operation, and reads the export', () async {
    final client = CadenceClient(
      api: treble.Api(base: Uri.parse('https://orders.test'), wire: MkAppWire(app)),
      retry: const ClientRetry.none(),
    );
    final started = await Orders.startOrderExport(client, '2026-11');
    final status = (started as treble.Ok<EndpointResponse>).value as Answered<Object?>;

    final finished = client.waitFor(status.body! as OperationStatus, pause: (_) => app.jobs.runUntilSettled());
    final done = ((await finished) as treble.Ok<OperationStatus>).value;
    expect(done.state, OperationState.succeeded);

    final export = await Orders.getOrderExport(client, 'orders-2026-11');
    final body = ((export as treble.Ok<EndpointResponse>).value as Answered<Object?>).body! as OrderExport;
    expect((body.orderCount, body.totalCents), (2, 34500));
  });

  test('on Lambda, the HTTP function starts the operation, and the job function runs it from SQS', () async {
    final built = buildOrdersApp(root, logs: const LogPolicy(outputs: []));
    final orders = built.valueOrNull!;
    Future<Map<String, Object?>> invoke(Map<String, Object?> event) async {
      final invocation = Invocation(
        requestId: 'inv_1',
        deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
        functionArn: 'arn:test',
        payload: event,
      );
      final reply = (await LambdaRuntime.answer(orders, EventFormats.auto(), invocation)).valueOrNull!;
      await reply.afterResponse?.call();
      return (reply as BufferedReply).payload! as Map<String, Object?>;
    }

    final started = await invoke(_gatewayEvent('POST', '/order-exports', body: {'month': '2026-11'}));
    expect(started['statusCode'], 202);
    final id = (jsonDecode(started['body']! as String) as Map<String, Object?>)['id']! as String;

    final batch = {'Records': root.jobs.queued.map(_sqsRecordOf).toList()};
    final answered = await answerSqsBatch(JobRunner.of(orders), batch);
    expect(answered['batchItemFailures'], isEmpty);

    final read = await invoke(_gatewayEvent('GET', '/operations/$id'));
    expect(jsonDecode(read['body']! as String), containsPair('state', 'succeeded'));
  });
}
