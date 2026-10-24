/// The tenants, their plans, and the endpoints `GetReport` and `ExportReport`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The plan of a tenant. The plan gives the sizes of the limits of the tenant.
enum Plan {
  /// 10 requests in each minute, and 200 in each month.
  free(rate: 10, monthlyCalls: 200),

  /// 100 requests in each minute, and 100 000 in each month.
  pro(rate: 100, monthlyCalls: 100000);

  const Plan({required this.rate, required this.monthlyCalls});

  /// The requests of the tenant in each minute.
  final int rate;

  /// The requests of the tenant in each calendar month, in UTC.
  final int monthlyCalls;
}

/// A report of a tenant.
final class Report {
  /// Makes the report.
  const Report({required this.id, required this.tenant, required this.title});

  /// The public id, for example `rep_1`.
  final String id;

  /// The id of the tenant that has the report.
  final String tenant;

  /// The title.
  final String title;

  /// The contract of a report in a response.
  static const contract = Contract<Report>(name: 'Report', schema: ObjectRule(_read), toData: _toData);

  static Checked<Report> _read(ObjectReader f) {
    final id = f.required('id', const Described(TextRule(), 'The public id of the report.'));
    final title = f.required('title', const Described(TextRule(), 'The title of the report.'));
    return f.build(() => Report(id: id(), tenant: '', title: title()));
  }

  static Object? _toData(Report report) => {'id': report.id, 'title': report.title};
}

/// The root of the recipe: the tenants, their users and their reports, in memory.
final class ReportsRoot {
  /// Makes the root.
  const ReportsRoot({required this.plans, required this.users, required this.reports});

  /// The plan of each tenant, by the id of the tenant.
  final Map<String, Plan> plans;

  /// The tenant of each user, by the subject of the user.
  final Map<String, String> users;

  /// The reports by id.
  final Map<String, Report> reports;
}

Checked<String> _readReportId(RequestReader r) {
  final id = r.path('reportId', const Described(TextRule(maxLength: 40), 'The id of the report.'));
  return r.build(() => id());
}

/// `GET /reports/:reportId`: a report of the tenant of the caller. The limits of the app apply.
const getReport = Endpoint<String>.get(
  '/reports/:reportId',
  name: 'GetReport',
  incoming: RequestContract(name: 'IncomingGetReport', read: _readReportId),
  authentication: Authentication.required,
  description: 'Get a report of the tenant of the caller.',
  responses: {200: ResponseSpec.of(Report.contract)},
  issues: {NotFound.info},
);

// #docregion export
/// `GET /reports/:reportId/export`: an expensive export. A tenant can do 3 in each hour. The limits of the app also
/// apply.
const exportReport = Endpoint<String>.get(
  '/reports/:reportId/export',
  name: 'ExportReport',
  incoming: RequestContract(name: 'IncomingExportReport', read: _readReportId),
  authentication: Authentication.required,
  description: 'Export a report of the tenant of the caller.',
  rateLimits: [RateLimit.perTenant(3, per: Duration(hours: 1), name: 'exports')],
  responses: {200: ResponseSpec.of(Report.contract)},
  issues: {NotFound.info},
);
// #enddocregion export

/// Gives a report of the tenant of the caller. A report of an other tenant is `404`.
final class ReportHandler extends ActionHandler<String> {
  /// Makes the handler.
  const ReportHandler(this.root);

  /// The root of the app.
  final ReportsRoot root;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (root.reports[incoming]) {
    final report? when report.tenant == ctx.identity?.tenant => Reply.ok(Report.contract.of(report)),
    _ => Reply.fail(NotFound('report', incoming)),
  };
}
