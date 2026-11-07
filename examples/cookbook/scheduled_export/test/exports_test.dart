import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cookbook_scheduled_export/app.dart';
import 'package:cookbook_scheduled_export/exports.dart';
import 'package:test/test.dart';

void main() {
  late ExportsRoot root;
  late MkApp<ExportsRoot> app;

  setUp(() {
    root = ExportsRoot(
      sales: [
        Sale(id: 'sal_1', sku: 'lamp', quantity: 1, amountCents: 4500, soldAt: DateTime.utc(2026, 12, 8, 9)),
        Sale(id: 'sal_2', sku: 'desk', quantity: 2, amountCents: 30000, soldAt: DateTime.utc(2026, 12, 8, 17)),
        Sale(id: 'sal_3', sku: 'lamp', quantity: 1, amountCents: 4500, soldAt: DateTime.utc(2026, 12, 9, 1)),
      ],
    );
    app = MkApp(
      routes: exportRoutes,
      dependencies: root,
      jobs: Jobs(registry: exportJobs),
      clock: MkClock(DateTime.utc(2026, 12, 9, 1, 30)),
    );
  });

  // #docregion test
  test('at 02:00 the job makes the export of the day before', () async {
    expect((await app.jobs.runDue()).ran(dailySalesExport), isEmpty, reason: 'it is 01:30');
    app.clock.advance(const Duration(minutes: 30));
    expect((await app.jobs.runDue()).ran(dailySalesExport), hasLength(1));

    final export = await app.send(MkRequest.get('/exports/sales-2026-12-08'));
    expect(
      export,
      hasData(allOf(containsPair('row_count', 2), containsPair('rows', '/exports/sales-2026-12-08/rows'))),
    );
  });

  test('the client downloads the rows as CSV, or as NDJSON by default', () async {
    app.clock.advance(const Duration(minutes: 30));
    await app.jobs.runDue();

    final csv = await app.send(MkRequest.get('/exports/sales-2026-12-08/rows').accept('text/csv'));
    expect(utf8.decode(csv.bytes).split('\r\n').take(3), [
      'id,sku,quantity,amount_cents,sold_at',
      'sal_1,lamp,1,4500,2026-12-08T09:00:00.000Z',
      'sal_2,desk,2,30000,2026-12-08T17:00:00.000Z',
    ]);
    final ndjson = await app.send(MkRequest.get('/exports/sales-2026-12-08/rows'));
    expect(ndjson.items(Sale.contract).valueOrNull?.map((sale) => sale.id), ['sal_1', 'sal_2']);
  });
  // #enddocregion test

  test('a second run of the same slot replaces the export', () async {
    app.clock.advance(const Duration(minutes: 30));
    await app.jobs.runDue();
    root.sales.add(
      Sale(id: 'sal_4', sku: 'desk', quantity: 1, amountCents: 15000, soldAt: DateTime.utc(2026, 12, 8, 20)),
    );
    await app.jobs.enqueue(dailySalesExport, DateTime.utc(2026, 12, 9, 2));
    await app.jobs.runQueued();
    expect(root.exports.keys, ['sales-2026-12-08']);
    expect(root.exports['sales-2026-12-08']!.rows, hasLength(3));
  });

  test('an export that does not exist is 404', () async {
    expect(await app.send(MkRequest.get('/exports/sales-2026-01-01/rows')), hasProblem(status: 404));
  });
}
