import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id());
}

const _getNote = Endpoint<String>.get(
  '/notes/:id',
  name: 'GetNote',
  incoming: RequestContract<String>(name: 'IncomingGetNote', read: _readId),
  authentication: Authentication.none,
  responses: {204: ResponseSpec.empty()},
);

final class _Read extends ActionHandler<String> {
  const _Read();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

/// Records a metric with the raw path and the request id as dimensions. Do not do this in an app.
final class _RawPath implements Interceptor<String> {
  const _RawPath(this.export);

  final MetricExport export;

  @override
  Future<RawResponse> intercept(Exchange<String> exchange, Next<String> next) async {
    export.record(
      Metric(
        'notes.read',
        MetricKind.counter,
        1,
        dimensions: {'path': exchange.request.uri.path, 'request': exchange.request.meta.requestId},
      ),
    );
    return next(exchange);
  }
}

MkApp<String> _app(MkTelemetry telemetry, {List<Interceptor<String>> interceptors = const []}) => MkApp<String>(
  routes: [Route.of(_getNote, (_) => const _Read())],
  dependencies: 'deps',
  interceptors: interceptors,
  observability: telemetry.observability,
);

void main() {
  test('MkTelemetry keeps the standard metrics and the log lines of the app', () async {
    final telemetry = MkTelemetry();
    final app = _app(telemetry);
    await app.send(MkRequest.get('/notes/n_1'));
    await app.send(MkRequest.get('/notes/n_2'));
    expect(telemetry.metric(StandardMetrics.versionUsed, {'endpoint': 'GetNote'}), 2);
    final durations = telemetry.metrics.where((metric) => metric.name == StandardMetrics.duration);
    expect(durations.map((metric) => metric.dimensions['route']), ['/notes/:id', '/notes/:id']);
    expect(telemetry.metric(StandardMetrics.issues), 0);
    expect(telemetry.logs.records, contains(hasLog(message: startsWith('204 at'), fields: {'path': '/notes/n_1'})));
    expectBoundedCardinality(telemetry);
  });

  test('expectBoundedCardinality fails for a raw path and for an id, and lists each problem', () async {
    final telemetry = MkTelemetry();
    final app = _app(telemetry, interceptors: [_RawPath(telemetry.export)]);
    await app.send(MkRequest.get('/notes/n_1'));
    expect(
      () => expectBoundedCardinality(telemetry),
      throwsA(
        isA<TestFailure>().having(
          (failure) => failure.message,
          'message',
          allOf(contains('notes.read: the dimension path has the raw path /notes/n_1'), contains('dimension request')),
        ),
      ),
    );
  });

  test('expectBoundedCardinality fails for a dimension with more values than the maximum', () {
    final telemetry = MkTelemetry();
    for (var i = 0; i < 3; i++) {
      telemetry.export.record(Metric('jobs.run', MetricKind.counter, 1, dimensions: {'job': 'job_$i'}));
    }
    expectBoundedCardinality(telemetry, maxValues: 3);
    expect(
      () => expectBoundedCardinality(telemetry, maxValues: 2),
      throwsA(
        isA<TestFailure>().having(
          (failure) => failure.message,
          'message',
          contains('jobs.run: the dimension job has 3 values. The maximum is 2.'),
        ),
      ),
    );
  });

  test('a static route can be its own template', () async {
    final telemetry = MkTelemetry();
    telemetry.logs.logger.info('x', {'path': '/health', 'routeTemplate': '/health'});
    telemetry.export.record(const Metric('checks', MetricKind.counter, 1, dimensions: {'route': '/health'}));
    expectBoundedCardinality(telemetry);
  });
}
