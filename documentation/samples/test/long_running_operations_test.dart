import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/guides/long_running_operations.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion test
void main() {
  final store = InMemoryOperationStore();
  final app = MkApp(
    routes: LongRunningOperations.routes,
    dependencies: ReportDeps(store),
    jobs: Jobs(registry: JobRegistry([LongRunningOperations.buildReport])),
    operations: store,
  );

  test('POST starts the report, and the status gives the file at the end', () async {
    final started = await app.send(MkRequest.post('/reports/2026-11'));
    expect(started.headers.first('retry-after'), '5');
    final status = await expectOperation(app, started);
    expect(status.location, Uri.parse('/files/report-2026-11.csv'));
  });
}
// #enddocregion test
