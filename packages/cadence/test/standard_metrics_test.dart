import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/memory_work.dart' show get;

final class Purged {
  const Purged();
}

final class Broken {
  const Broken();
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

const _purge = Endpoint<String>.get(
  '/purge/:id',
  name: 'Purge',
  incoming: RequestContract<String>(name: 'IncomingPurge', read: _readId),
  authentication: .none,
  responses: {204: ResponseSpec.empty()},
);

/// Records `Purged` and `Broken` for the id `both`, and no effect for another id.
final class _Purge extends ActionHandler<String> {
  const _Purge();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    if (incoming == 'both') {
      ctx.effects
        ..record(const Purged())
        ..record(const Broken());
    }
    return const Reply.noContent();
  }
}

/// An export that keeps each measurement.
final class _Keep implements MetricExport {
  final metrics = <Metric>[];

  @override
  void record(Metric metric) => metrics.add(metric);

  List<Map<String, String>> named(String name) => [
    for (final metric in metrics)
      if (metric.name == name) metric.dimensions,
  ];
}

App<String, String> _app(MetricExport export) => App.build<String, String>(
  routes: [Route<String, String>.of(_purge, (_) => const _Purge())],
  root: 'root',
  work: TransactionUnitOfWork<String, String, String>(
    begin: (_, _) async => const Pass('tx'),
    bind: (root, _, _) => root,
    commit: (_) async => Checked.ok,
    rollback: (_) async => Checked.ok,
  ),
  effects: EffectHandling(
    registry: EffectRegistry<String>([
      EffectRoute.afterCommit<Purged, String>(handle: (_, _, _) async => Checked.ok),
      EffectRoute.afterCommit<Broken, String>(handle: (_, _, _) async => Fail(Issues.single(const Unavailable()))),
    ]),
  ),
  observability: Observability(
    logs: LogPolicy.json(write: (_) {}),
    metrics: export,
  ),
).valueOrNull!;

/// A request to `/purge/none` with the [method].
RawRequest requestWith(HttpMethod method) => RawRequest(
  method: method,
  uri: Uri.parse('/purge/none'),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

/// A trace of a refund at the limit of the rate, with a note of each kind.
final notedTrace = DecisionTrace(
  requestId: const RequestId('req_1'),
  startedAt: DateTime.utc(2026, 12, 8),
  duration: const Duration(milliseconds: 3),
  status: 429,
  terminalNode: .isRateLimited,
  endpoint: 'CreateRefund',
  routeTemplate: '/refunds',
  steps: const [
    NoteRecorded(.zero, 'version', {'version': '2', 'source': 'header'}),
    NoteRecorded(.zero, 'deprecated_used', {'endpoint': 'CreateRefund', 'field': 'reason'}),
    NoteRecorded(.zero, 'deprecated_used', {'endpoint': 'CreateRefund', 'version': '2'}),
    NoteRecorded(.zero, 'deprecated_used', {
      'endpoint': 'CreateRefund',
      'field': '/body/meta/key_7',
      'fieldPattern': '/body/meta/*',
    }),
    NoteRecorded(.zero, 'idempotency', 'replay'),
    NoteRecorded(.zero, 'rate_limit.policy', 'per-caller'),
    WorkEvent(.zero, .begin),
    NoteRecorded(.zero, 'work.retry', 1),
    WorkEvent(.zero, .rollback),
    NoteRecorded(.zero, 'settle.policy', 'route'),
    NoteRecorded(.zero, 'contract.logged', 'OutgoingRefund'),
  ],
);

void main() {
  test('the default of Observability.metrics drops each measurement', () {
    expect(const Observability().metrics, isA<MetricExport>());
    expect(const Observability.stdout().metrics, isA<MetricExport>());
  });

  group('a request with a route', () {
    late _Keep keep;
    setUp(() async {
      keep = _Keep();
      await _app(keep).handle(get('/purge/none'));
    });

    test('gives the duration as a histogram in milliseconds, with the route template', () {
      final duration = keep.metrics.firstWhere((metric) => metric.name == StandardMetrics.duration);
      expect((duration.kind, duration.unit), (MetricKind.histogram, 'ms'));
      expect(duration.dimensions, {'method': 'GET', 'route': '/purge/:id', 'status': '204', 'version': '1'});
    });

    test('gives the version and the result of the work, and no issue', () {
      expect(keep.named(StandardMetrics.versionUsed), [
        {'endpoint': 'Purge', 'version': '1'},
      ]);
      expect(keep.named(StandardMetrics.settle), [
        {'outcome': 'commit', 'policy': 'app'},
      ]);
      expect(keep.named(StandardMetrics.issues), isEmpty);
    });
  });

  test('each method that the app does not know is _OTHER, so a client cannot make new metrics', () async {
    final keep = _Keep();
    final app = _app(keep);
    final statuses = await Future.wait(
      List.generate(50, (i) async => (await app.handle(requestWith(HttpMethod('X$i')))).response.status),
    );
    expect(statuses, everyElement(501));
    expect(keep.named(StandardMetrics.duration).map((dimensions) => dimensions['method']).toSet(), {
      StandardMetrics.otherMethod,
    });
  });

  test('a request with no route gives the duration with no raw path, and its issue', () async {
    final keep = _Keep();
    await _app(keep).handle(get('/orders/ord_1'));
    expect(keep.named(StandardMetrics.duration).single['route'], StandardMetrics.unmatched);
    expect(keep.named(StandardMetrics.issues), [
      {'code': 'cadence.not_found', 'source': 'resource', 'status': '404'},
    ]);
    expect(keep.named(StandardMetrics.versionUsed), isEmpty);
    expect(keep.named(StandardMetrics.settle), isEmpty);
  });

  test('each effect is recorded at the response, and delivered or failed after the response', () async {
    final keep = _Keep();
    final handled = await _app(keep).handle(get('/purge/both'));
    expect(keep.named(StandardMetrics.effects), [
      {'type': 'Purged', 'mode': 'afterCommit', 'outcome': 'recorded'},
      {'type': 'Broken', 'mode': 'afterCommit', 'outcome': 'recorded'},
    ]);
    await handled.afterResponse!();
    expect(keep.named(StandardMetrics.effects).skip(2), [
      {'type': 'Purged', 'mode': 'afterCommit', 'outcome': 'delivered'},
      {'type': 'Broken', 'mode': 'afterCommit', 'outcome': 'failed'},
    ]);
  });

  test('an export that throws does not change the response', () async {
    final app = _app(MetricExport.composite([MetricExport.stdout(write: (_) => throw StateError('closed'))]));
    expect((await app.handle(get('/purge/none'))).response.status, 204);
  });

  group('the notes of the trace', () {
    final metrics = StandardMetrics.ofRequest(notedTrace, 'POST');
    Map<String, String> one(String name) => metrics.singleWhere((metric) => metric.name == name).dimensions;

    for (final (name, dimensions) in [
      (StandardMetrics.duration, {'method': 'POST', 'route': '/refunds', 'status': '429', 'version': '2'}),
      (StandardMetrics.versionUsed, {'endpoint': 'CreateRefund', 'version': '2'}),
      (StandardMetrics.settle, {'outcome': 'rollback', 'policy': 'route'}),
      (StandardMetrics.retries, {'endpoint': 'CreateRefund'}),
      (StandardMetrics.idempotency, {'endpoint': 'CreateRefund', 'outcome': 'replay'}),
      (StandardMetrics.rateLimited, {'endpoint': 'CreateRefund', 'policy': 'per-caller'}),
      (StandardMetrics.contractViolations, {'contract': 'OutgoingRefund', 'direction': 'outgoing'}),
    ]) {
      test('give the metric $name', () {
        expect(one(name), dimensions);
      });
    }

    test('give a metric for each deprecated use, with the pattern of a field', () {
      expect(metrics.where((metric) => metric.name == StandardMetrics.deprecatedUsed).map((m) => m.dimensions), [
        {'endpoint': 'CreateRefund', 'field': 'reason'},
        {'endpoint': 'CreateRefund', 'version': '2'},
        {'endpoint': 'CreateRefund', 'field': '/body/meta/*'},
      ]);
    });

    test('give counters, and the duration', () {
      expect(metrics.every((metric) => metric.kind == .counter || metric.name == StandardMetrics.duration), isTrue);
    });
  });
}
