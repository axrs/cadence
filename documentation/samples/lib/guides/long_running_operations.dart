/// The samples of the guide to long-running operations.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:treble/treble.dart' as treble;

/// The job, the endpoint and the routes of the samples.
abstract final class LongRunningOperations {
  // #docregion job
  /// Makes the report of a month. A real job writes the file to a file store.
  static final buildReport = Job<String, ReportDeps>(
    name: 'BuildReport',
    incoming: incomingMonth,
    create: (_) => const BuildReportHandler(),
    timeout: const Duration(minutes: 10),
  );
  // #enddocregion job

  /// The contract of the month of a report, for example `2026-11`.
  static const incomingMonth = Contract<String>(name: 'IncomingMonth', schema: TextRule(minLength: 7), toData: _same);

  static String _same(String value) => value;

  // #docregion endpoint
  /// `POST /reports/:month`: starts the report, and answers `202` with the status of the operation.
  static const startReport = Endpoint.post(
    '/reports/:month',
    name: 'StartReport',
    incoming: RequestContract(name: 'IncomingStartReport', read: _readMonth),
    authentication: .optional,
    idempotency: Idempotency.notApplicable(reason: 'each call starts a new report'),
    responses: {202: ResponseSpec.of(OperationStatus.contract)},
  );
  // #enddocregion endpoint

  static Checked<String> _readMonth(RequestReader r) {
    final value = r.path('month', const TextRule(minLength: 7));
    return r.build(() => value.value);
  }

  // #docregion routes
  /// The status resource: `GET` and `DELETE /operations/:operationId`.
  static final statusResource = Operations<ReportDeps>(store: (deps) => deps.operations, cancellable: true);

  /// The routes of the app.
  static final routes = [
    Route<String, ReportDeps>.of(startReport, (_) => const StartReportHandler()),
    ...statusResource.routes,
  ];

  /// Builds the app. The engine adds each pending operation to the store, in the work of the request.
  static Checked<App<ReportDeps, ReportDeps>> build(ReportDeps root, UnitOfWork<ReportDeps, ReportDeps> work) =>
      App.build(
        routes: routes,
        root: root,
        work: work,
        jobs: JobRegistry([buildReport]),
        operations: (deps) => deps.operations,
      );
  // #enddocregion routes

  // #docregion client
  /// Starts the report of [month] with the Dart client, and waits for its end.
  static Future<Uri?> report(CadenceClient client, String month) async {
    final started = await startReport(client, month);
    if (started case treble.Ok(value: Answered(body: final OperationStatus status))) {
      final finished = await client.waitFor(status, timeout: const Duration(minutes: 15));
      if (finished case treble.Ok(value: OperationStatus(state: .succeeded, :final location))) return location;
    }
    return null;
  }

  // #enddocregion client
}

/// The dependencies of the samples: the store of the operations.
final class ReportDeps {
  /// Makes the dependencies.
  const ReportDeps(this.operations);

  /// The store of the operations.
  final OperationStore operations;

  @override
  String toString() => 'ReportDeps';
}

// #docregion handler
/// Starts the report. The job starts after the commit.
final class StartReportHandler extends ActionHandler<String> {
  /// Makes the handler.
  const StartReportHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final operation = ctx.effects.startOperation(LongRunningOperations.buildReport, incoming);
    return Reply.operation(operation, retryAfter: const Duration(seconds: 5));
  }
}

/// Makes the report. It tells the progress, and gives the location of the file.
final class BuildReportHandler extends JobHandler<String> {
  /// Makes the handler.
  const BuildReportHandler();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    await ctx.progress(0.5, message: 'the orders are read');
    return Pass(JobOutcome.done(location: Uri.parse('/files/report-$job.csv')));
  }
}

// #enddocregion handler
