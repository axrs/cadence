import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:test/test.dart';
import 'package:treble/mock.dart';
import 'package:treble/treble.dart' as treble;

/// The values of the tests.
abstract final class OperationWaitTest {
  /// The status of the `202`.
  static final started = OperationStatus.pending('op_1', 'ExportOrders', DateTime.utc(2026, 12, 10));

  /// The answer with the [status].
  static MkAnswer answer(OperationStatus status, {String? retryAfter}) => .json(
    200,
    OperationStatus.toData(status),
  ).copyWith(headers: treble.Headers.of({'content-type': 'application/json', 'retry-after': ?retryAfter}));
}

void main() {
  late MkWire wire;
  late CadenceClient client;
  late List<Duration> waits;

  setUp(() {
    wire = MkWire();
    waits = [];
    client = CadenceClient(
      api: treble.Api(base: Uri.parse('https://shop.test'), wire: wire),
      retry: const ClientRetry.none(),
    );
  });

  Future<void> pause(Duration wait) => .sync(() => waits.add(wait));
  final at = DateTime.utc(2026, 12, 10, 1);

  test('the client reads the status with a backoff until the operation is finished', () async {
    final running = OperationWaitTest.started.to(.running, at, fraction: 0.5);
    final done = running.to(.succeeded, at, fraction: 1, resultAt: Uri.parse('/files/orders.csv'));
    wire
      ..next(OperationWaitTest.answer(running))
      ..next(OperationWaitTest.answer(running, retryAfter: '10'))
      ..next(OperationWaitTest.answer(done));
    final result = await client.waitFor(OperationWaitTest.started, pause: pause);
    final status = (result as treble.Ok<OperationStatus>).value;
    expect((status.state, status.location), (OperationState.succeeded, Uri.parse('/files/orders.csv')));
    expect(waits, const [Duration(seconds: 1), Duration(seconds: 2), Duration(seconds: 10)]);
    expect(wire.take().valueOrNull?.uri.path, '/operations/op_1');
  });

  test('a finished status gives no request', () async {
    final done = OperationWaitTest.started.to(.cancelled, at);
    expect(await client.waitFor(done, pause: pause), isA<treble.Ok<OperationStatus>>());
    expect(waits, isEmpty);
  });

  test('a problem of the server gives OperationProblem', () async {
    wire.next(
      MkAnswer.json(404, {
        'type': 'about:blank',
        'title': 'Not found',
        'status': 404,
        'issues': [
          {'code': 'cadence.not_found', 'source': 'resource'},
        ],
      }).copyWith(headers: treble.Headers.of({'content-type': 'application/problem+json'})),
    );
    final result = await client.waitFor(OperationWaitTest.started, pause: pause);
    final failure = (result as treble.Err<OperationStatus>).failure;
    expect(failure, isA<OperationProblem>().having((problem) => problem.response.status, 'status', 404));
  });

  test('the wait stops with TimeoutFailure after the timeout', () async {
    final running = OperationWaitTest.started.to(.running, at);
    for (var i = 0; i < 3; i++) {
      wire.next(OperationWaitTest.answer(running));
    }
    final result = await client.waitFor(OperationWaitTest.started, pause: pause, timeout: const Duration(seconds: 5));
    expect((result as treble.Err<OperationStatus>).failure, isA<treble.TimeoutFailure>());
    expect(waits, const [Duration(seconds: 1), Duration(seconds: 2)]);
  });
}
