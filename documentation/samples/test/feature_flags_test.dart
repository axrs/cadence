import 'package:cadence_doc_samples/guides/feature_flags.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion test
void main() {
  test('the flag new-search turns GET /search on', () async {
    final flags = MkFlags();
    final app = MkApp(routes: FeatureFlags.routes, dependencies: 'none', flags: flags);
    expect(await app.send(MkRequest.get('/search')), hasStatus(404));
    flags.set(FeatureFlags.newSearch, true);
    expect(await app.send(MkRequest.get('/search')), hasData({'order': 'newest'}));
  });

  test('the flag ranking selects the order, and the trace has each evaluation', () async {
    final flags = MkFlags({'new-search': true, 'ranking': 'relevance'});
    final app = MkApp(routes: FeatureFlags.routes, dependencies: 'none', flags: flags);
    final res = await app.send(MkRequest.get('/search'));
    expect(res, hasData({'order': 'relevance'}));
    expect(res.trace, hasNote('flag', {'name': 'ranking', 'value': 'relevance', 'fallback': false}));
  });
}
// #enddocregion test
