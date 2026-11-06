import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/operations/health.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  late NoteStore store;
  late MetricRegistry registry;

  // #docregion test
  MkApp<NotesDeps> appOf(Authenticator<NotesDeps> authenticator) => MkApp(
    routes: routesWithAdmin(registry, store),
    dependencies: (notes: store),
    authenticator: authenticator,
    work: const UnitOfWork.none(reason: 'the notes are in memory'),
    observability: Observability(metrics: registry), // The engine adds the standard metrics.
  );

  setUp(() {
    store = NoteStore({'nte_1': const Note('Buy milk')});
    registry = MetricRegistry();
    addNoteMetrics(registry, store);
  });

  test('a load balancer calls ping and health with no credentials', () async {
    final app = appOf(MkAuthenticator.anonymous());
    expect(await app.send(MkRequest.get('/_admin/ping')), hasStatus(200));
    expect(await app.send(MkRequest.get('/_admin/health')), hasStatus(200));
    expect(await app.send(MkRequest.get('/_admin/metrics')), hasStatus(401));
  });

  test('a failed check gives 503 with one issue for each failed check', () async {
    for (var i = 0; i < 10001; i++) {
      store.notes['nte_x$i'] = const Note('more');
    }
    final res = await appOf(MkAuthenticator.anonymous()).send(MkRequest.get('/_admin/health'));
    expect(res, hasProblem(status: 503, issues: [hasIssue(code: 'cadence.health_check_failed')]));
  });

  test('an operator reads the metrics as JSON', () async {
    final app = appOf(MkAuthenticator.as('ops', scopes: {'cadence:admin'}));
    await app.send(MkRequest.get('/notes/nte_1'));
    final res = await app.send(MkRequest.get('/_admin/metrics'));
    expect(res, hasData(containsPair('gauges', containsPair('notes.count', {'value': 1}))));
    final timers = (res.data! as Map)['timers']! as Map;
    expect(timers.keys, contains('http.server.request.duration{method=GET,route=/notes/:noteId,status=2xx,version=1}'));
  });
  // #enddocregion test
}
