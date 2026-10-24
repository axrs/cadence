# A scheduled export to download

Make an export of the sales of each day at night, and let a client download its rows as CSV or NDJSON. This page
describes cadence 0.1, a pre-release. The code is in
[`examples/cookbook/scheduled_export`](../../examples/cookbook/scheduled_export).

## The problem

A finance team wants the sales of each day in a spreadsheet the next morning. The export must run at a fixed
time, also after the server was down at that time. A second run must not make a second export. The download can
have many rows, so the server must not keep all of them in one body.

## The solution

- A scheduled job, `DailySalesExport`, runs each night at 02:00 UTC. Its input is the slot, and it collects the
  sales of the day before the slot.
- The day gives the id of the export, for example `sales-2026-12-08`. A second run of the same slot replaces the
  export.
- If the server was down at 02:00, the scheduler runs the latest missed slot when it starts (`CatchUp.latestOnly`,
  the default).
- `GET /exports/:exportId` gives a summary with the number of rows and the path of the rows.
- `GET /exports/:exportId/rows` gives the rows as a stream. The client chooses the form with `Accept`: NDJSON is
  the default, and `text/csv` gives a header row and one row for each sale.

## The code

The scheduled job:

<!-- sample: ../../examples/cookbook/scheduled_export/lib/exports.dart#job -->
```dart
/// Makes the export of the sales of the day before, each night at 02:00 UTC.
///
/// If the server was down at 02:00, the scheduler runs the latest missed slot when it starts (`CatchUp.latestOnly`).
const dailySalesExport = ScheduledJob<ExportsRoot>(
  name: 'DailySalesExport',
  schedule: Schedule.cron('0 2 * * *', zone: 'UTC'),
  create: DailySalesExportHandler.new,
);

/// Collects the sales of the day before the slot into one export. A second run of the slot gives the same id, so
/// it replaces the export and does not add a second one.
final class DailySalesExportHandler extends JobHandler<DateTime> {
  /// Makes the handler.
  DailySalesExportHandler(this.root);

  /// The root of the app.
  final ExportsRoot root;

  @override
  Future<Checked<JobOutcome>> run(DateTime slot, JobContext ctx) async {
    final day = DateTime.utc(slot.year, slot.month, slot.day).subtract(const Duration(days: 1));
    final next = day.add(const Duration(days: 1));
    final rows = [
      for (final sale in root.sales)
        if (!sale.soldAt.isBefore(day) && sale.soldAt.isBefore(next)) sale,
    ];
    final export = SalesExport(id: SalesExport.idOf(day), day: day, rows: rows, madeAt: ctx.clock.now());
    root.exports[export.id] = export;
    return Pass(JobOutcome.done(note: '${rows.length} rows'));
  }
}
```

The two endpoints, and the handler of the download:

<!-- sample: ../../examples/cookbook/scheduled_export/lib/exports.dart#endpoints -->
```dart
/// `GET /exports/:exportId`: the export of one day, with the link to its rows.
const getExport = Endpoint<String>.get(
  '/exports/:exportId',
  name: 'GetExport',
  incoming: RequestContract(name: 'IncomingGetExport', read: _readExportId),
  authentication: Authentication.none,
  description: 'Get the export of the sales of one day.',
  responses: {200: ResponseSpec.of(SalesExport.contract)},
  issues: {NotFound.info},
);

/// `GET /exports/:exportId/rows`: the rows of an export, as a stream. `Accept: text/csv` gives CSV.
const downloadExport = Endpoint<String>.get(
  '/exports/:exportId/rows',
  name: 'DownloadExport',
  incoming: RequestContract(name: 'IncomingDownloadExport', read: _readExportId),
  authentication: Authentication.none,
  description: 'Download the rows of an export, as NDJSON or CSV.',
  responses: {200: ResponseSpec.stream(Sale.contract)},
  issues: {NotFound.info},
);

/// Gives the rows of the export as a stream. The engine writes each row when the client can take it.
final class DownloadExportHandler extends ActionHandler<String> {
  /// Makes the handler.
  const DownloadExportHandler(this.root);

  /// The root of the app.
  final ExportsRoot root;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (root.exports[incoming]) {
    final export? => Reply.ok(StreamedPayload(Sale.contract, Stream.fromIterable(export.rows.map(Pass.new)))),
    null => Reply.fail(NotFound('export', incoming)),
  };
}
```

The contract of a row is flat, so each field is one column of the CSV. The engine checks each row against the
contract when it sends it. The app has the jobs, a unit of work, an outbox and a job store, as in
[a webhook that starts a job](webhook-to-job.md). `bin/server.dart` serves the app with `jobs: true`, so the
scheduler and the workers run in the same process.

## The tests

`MkApp` has an `MkClock`. `app.jobs.runDue()` enqueues the slots that are due at the time of the clock, then runs
them:

<!-- sample: ../../examples/cookbook/scheduled_export/test/exports_test.dart#test -->
```dart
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
```

The recipe also tests that a second run of a slot replaces the export, and that an export that does not exist is
`404`.

## Variations

- **A large export.** Keep the rows in a store, and give the stream of the store to `StreamedPayload`, for
  example a database cursor. The server sends each row when the client can take it. See
  [Streamed responses and exports](../guides/streaming.md).
- **A file to keep.** Write the CSV to object storage in the job, and give the client a link to the file.
- **Each tenant at its own time.** Use one scheduled job for each time zone, with
  `Schedule.cron('0 2 * * *', zone: 'Australia/Brisbane')`.
- **Tell the team.** Record an event effect at the end of the job, for example to send an email with the link.

