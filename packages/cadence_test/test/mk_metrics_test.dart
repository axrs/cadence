import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

const _getNote = Endpoint<String>.get(
  '/notes/:id',
  name: 'GetNote',
  incoming: RequestContract<String>(name: 'IncomingGetNote', read: _readId),
  authentication: .none,
  responses: {204: ResponseSpec.empty()},
);

final class _Read extends ActionHandler<String> {
  const _Read();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

void main() {
  group('MkMetrics of an app after three requests', () {
    late MkMetrics metrics;
    setUp(() async {
      metrics = MkMetrics();
      final app = MkApp<String>(
        routes: [Route.of(_getNote, (_) => const _Read())],
        deps: 'deps',
        observability: Observability(metrics: metrics),
      );
      await app.send(MkRequest.get('/notes/n_1'));
      await app.send(MkRequest.get('/notes/n_2'));
      await app.send(MkRequest.get('/other'));
    });

    test('hasTimer sums each entry of a name', () {
      expect(metrics, hasTimer(StandardMetrics.duration, count: 3));
    });

    test('hasTimer sums the entries with the dimensions', () {
      expect(
        metrics,
        hasTimer(StandardMetrics.duration, count: 2, dimensions: {'route': '/notes/:id', 'status': '2xx'}),
      );
      expect(metrics, hasTimer(StandardMetrics.duration, count: greaterThan(0), dimensions: {'status': '4xx'}));
      expect(metrics, isNot(hasTimer(StandardMetrics.duration, dimensions: {'status': '5xx'})));
    });

    test('hasMeter reads the meters of the standard metrics', () {
      expect(metrics, hasMeter(StandardMetrics.versionUsed, count: 2, dimensions: {'endpoint': 'GetNote'}));
      expect(metrics, isNot(hasMeter('notes.read')));
    });
  });

  test('the matchers read counters, histograms and gauges, and MkMetrics moves the rates with its clock', () {
    final metrics = MkMetrics();
    metrics.registry.counter('connections').increment(by: 3);
    metrics.registry.histogram('body.size').update(120);
    metrics.registry.gauge('outbox.pending', () => 4);
    metrics.registry.meter('orders').mark(by: 10);
    expect(metrics.registry, hasCounter('connections', count: 3));
    expect(metrics, hasHistogram('body.size', count: 1));
    expect(metrics, hasGauge('outbox.pending', value: 4));
    expect(metrics, isNot(hasGauge('outbox.pending', value: 5)));

    metrics.clock.advance(const Duration(seconds: 5));
    expect(metrics.registry.meter('orders').oneMinuteRate, closeTo(2, 1e-9));
  });

  test('a mismatch tells what the registry has', () {
    final metrics = MkMetrics()..registry.timer('jobs').updateMillis(3);
    String mismatch(Matcher matcher, Object? item) =>
        matcher.describeMismatch(item, StringDescription(), {}, false).toString();
    expect(mismatch(hasTimer('jobs', count: 2), metrics), 'has a count of 1');
    expect(mismatch(hasTimer('queue'), metrics), 'has no timer queue with {}');
    expect(mismatch(hasTimer('jobs'), 'text'), 'is not a metric registry');
    expect(
      StringDescription().addDescriptionOf(hasTimer('jobs', count: 2, dimensions: {'a': 'b'})).toString(),
      'a timer jobs with {a: b} and a count of <2>',
    );
  });
}
