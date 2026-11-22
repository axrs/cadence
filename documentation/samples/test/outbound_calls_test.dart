import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/guides/outbound_calls.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  // #docregion test
  late MkClock clock;
  late List<ArchiveAnswer> answers;
  late Archive archive;
  late MkApp<Archive> app;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 13, 10));
    answers = [];
    // The client of the test gives the next answer of the list.
    archive = Archive(Uri.parse('http://archive.test'), (url, headers) async => answers.removeAt(0), clock: clock);
    app = MkApp(
      routes: [Route.of(getArchived, (archive) => GetArchivedHandler(archive))],
      dependencies: archive,
      work: const UnitOfWork.none(reason: 'the archive is another service'),
    );
  });

  test('a 404 of the archive is a 404 of the app, and a 503 gives 503 with Retry-After', () async {
    answers.addAll([
      (status: 404, retryAfter: null, body: ''),
      (status: 503, retryAfter: '5', body: ''),
    ]);
    expect(await app.send(MkRequest.get('/archive/nte_1')), hasIssue(code: 'cadence.not_found'));
    final unavailable = await app.send(MkRequest.get('/archive/nte_1'));
    expect(unavailable.status, 503);
    expect(unavailable.headers['retry-after'], '5');
  });

  test('after 5 failed calls the breaker opens, and the app answers 503 with no call', () async {
    answers.addAll([for (var i = 0; i < 5; i++) (status: 500, retryAfter: null, body: '')]);
    for (var i = 0; i < 5; i++) {
      expect((await app.send(MkRequest.get('/archive/nte_1'))).status, 502);
    }
    expect(archive.breaker.state, BreakerState.open);
    clock.advance(const Duration(seconds: 15));
    final refused = await app.send(MkRequest.get('/archive/nte_1'));
    expect(refused.status, 503);
    expect(refused.headers['retry-after'], '5');

    clock.advance(const Duration(seconds: 5));
    answers.add((status: 200, retryAfter: null, body: 'Buy milk'));
    expect((await app.send(MkRequest.get('/archive/nte_1'))).status, 200);
    expect(archive.breaker.state, BreakerState.closed);
  });
  // #enddocregion test

  test('observe adds the gauges and gives the health check of the breaker', () async {
    final registry = MetricRegistry(clock: clock);
    final check = archive.observe(registry);
    expect(check.name, 'breaker.archive');
    expect((await check.run()).health.message, 'closed');
    expect(registry.toData()['gauges'], containsPair('cadence.breaker.state{name=archive}', {'value': 0}));
  });
}
