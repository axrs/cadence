/// The sales, the daily export of the sales, and the endpoints that give an export and its rows.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart' show FakeJobStore, FakeOutboxStore;

/// One sale.
final class Sale {
  /// Makes the sale.
  const Sale({
    required this.id,
    required this.sku,
    required this.quantity,
    required this.amountCents,
    required this.soldAt,
  });

  /// The public id, for example `sal_1`.
  final String id;

  /// The SKU of the item.
  final String sku;

  /// The number of items.
  final int quantity;

  /// The price of the sale, in cents.
  final int amountCents;

  /// The time of the sale, in UTC.
  final DateTime soldAt;

  /// The contract of a row of an export. Each field is flat, so a CSV row has one column for each field.
  static const contract = Contract<Sale>(name: 'SaleRow', schema: ObjectRule(_read), toData: _toData);

  static Checked<Sale> _read(ObjectReader f) {
    final id = f.required('id', const Described(TextRule(), 'The public id of the sale.'));
    final sku = f.required('sku', const Described(TextRule(), 'The SKU of the item.'));
    final quantity = f.required('quantity', const Described(Integer(min: 1), 'The number of items.'));
    final amount = f.required('amount_cents', const Described(Integer(min: 0), 'The price, in cents.'));
    final soldAt = f.required('sold_at', const Described(Timestamp(), 'The time of the sale, in UTC.'));
    return f.build(
      () =>
          Sale(id: id.value, sku: sku.value, quantity: quantity.value, amountCents: amount.value, soldAt: soldAt.value),
    );
  }

  static Object? _toData(Sale sale) => {
    'id': sale.id,
    'sku': sale.sku,
    'quantity': sale.quantity,
    'amount_cents': sale.amountCents,
    'sold_at': DataTimestamp(sale.soldAt),
  };
}

/// The export of the sales of one day.
final class SalesExport {
  /// Makes the export.
  const SalesExport({required this.id, required this.day, required this.rows, required this.madeAt});

  /// The id, for example `sales-2026-12-08`. The day gives the id, so a second run replaces the export.
  final String id;

  /// The day of the sales, at 00:00 UTC.
  final DateTime day;

  /// The sales of the day.
  final List<Sale> rows;

  /// The time when the job made the export.
  final DateTime madeAt;

  /// Gives the id of the export of the [day].
  static String idOf(DateTime day) => 'sales-${day.toIso8601String().substring(0, 10)}';

  /// The contract of an export in a response: its id, its day, the number of rows and the link to the rows.
  static const contract = Contract<SalesExport>(name: 'SalesExport', schema: ObjectRule(_read), toData: _toData);

  static Checked<SalesExport> _read(ObjectReader f) {
    final id = f.required('id', const Described(TextRule(), 'The id of the export.'));
    final day = f.required('day', const Described(Timestamp(), 'The day of the sales, at 00:00 UTC.'));
    f.required('row_count', const Described(Integer(min: 0), 'The number of rows.'));
    f.required('rows', const Described(TextRule(), 'The path of the rows, as NDJSON or CSV.'));
    final madeAt = f.required('made_at', const Described(Timestamp(), 'The time when the job made the export.'));
    // A client reads only the summary. The rows come from the path in `rows`.
    return f.build(() => SalesExport(id: id.value, day: day.value, rows: const [], madeAt: madeAt.value));
  }

  static Object? _toData(SalesExport export) => {
    'id': export.id,
    'day': DataTimestamp(export.day),
    'row_count': export.rows.length,
    'rows': '/exports/${export.id}/rows',
    'made_at': DataTimestamp(export.madeAt),
  };
}

/// The root of the recipe: the sales, the exports and the stores of the jobs, in memory.
final class ExportsRoot {
  /// Makes the root with the [sales].
  ExportsRoot({List<Sale> sales = const []}) : sales = [...sales], outbox = FakeOutboxStore(), jobs = FakeJobStore();

  /// The sales.
  final List<Sale> sales;

  /// The exports by id.
  final exports = <String, SalesExport>{};

  /// The outbox.
  final FakeOutboxStore outbox;

  /// The queue of the jobs.
  final FakeJobStore jobs;
}

// #docregion job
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
// #enddocregion job

Checked<String> _readExportId(RequestReader r) {
  final id = r.path('exportId', const Described(TextRule(maxLength: 40), 'The id of the export.'));
  return r.build(() => id.value);
}

// #docregion endpoints
/// `GET /exports/:exportId`: the export of one day, with the link to its rows.
const getExport = Endpoint<String>.get(
  '/exports/:exportId',
  name: 'GetExport',
  incoming: RequestContract(name: 'IncomingGetExport', read: _readExportId),
  authentication: .none,
  description: 'Get the export of the sales of one day.',
  responses: {200: ResponseSpec.of(SalesExport.contract)},
  issues: {NotFound.info},
);

/// `GET /exports/:exportId/rows`: the rows of an export, as a stream. `Accept: text/csv` gives CSV.
const downloadExport = Endpoint<String>.get(
  '/exports/:exportId/rows',
  name: 'DownloadExport',
  incoming: RequestContract(name: 'IncomingDownloadExport', read: _readExportId),
  authentication: .none,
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
    null => Reply.fail(NotFound('export', id: incoming)),
  };
}
// #enddocregion endpoints

/// Gives the export.
final class GetExportHandler extends ActionHandler<String> {
  /// Makes the handler.
  const GetExportHandler(this.root);

  /// The root of the app.
  final ExportsRoot root;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (root.exports[incoming]) {
    final export? => Reply.ok(SalesExport.contract.of(export)),
    null => Reply.fail(NotFound('export', id: incoming)),
  };
}
