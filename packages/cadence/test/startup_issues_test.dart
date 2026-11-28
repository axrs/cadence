import 'package:cadence/cadence.dart';
import 'package:cadence/src/app/startup_issues.dart' show collectStartupIssues;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

const incoming = RequestContract<String>(name: 'Incoming', read: readNothing);

Route<Object?, String> route(String name, String path) => Route.of(
  Endpoint<String>(
    name: name,
    method: HttpMethod.get,
    path: path,
    incoming: incoming,
    authentication: .none,
    responses: const {},
  ),
  (deps) => FakeHandler(name),
);

/// Each issue as text: the severity, the pointer, the code and the reason.
List<String> lines(Iterable<Issue> issues) => [
  for (final issue in issues)
    '${issue.severity.name} ${issue.at.pointer} ${issue.code} ${(issue.hint! as Because).reason}',
];

void main() {
  test('a build with three problems gives all three in one Fail, each with its route or setting', () {
    final startup = StartupIssues()
      ..route('GetProduct', const Required(), 'the route needs an authenticator')
      ..setting('idempotency', const Required(), 'CreateProduct declares idempotency')
      ..route('CreateProduct', const Required(), 'the route needs a unit of work');
    var built = false;
    final result = startup.finish(() => built = true);
    expect(built, isFalse);
    expect(lines(result.issuesOrNull!), [
      'error /routes/GetProduct cadence.required GetProduct: the route needs an authenticator',
      'error /settings/idempotency cadence.required idempotency: CreateProduct declares idempotency',
      'error /routes/CreateProduct cadence.required CreateProduct: the route needs a unit of work',
    ]);
    expect(result.issuesOrNull!.map((issue) => issue.source).toSet(), {IssueSource.internal});
  });

  test('warnings alone do not stop the build, and the collector keeps them', () {
    final startup = StartupIssues()..setting('work', const Required(), 'no unit of work is set', severity: .warning);
    expect(startup.hasErrors, isFalse);
    expect(startup.finish(() => 'app').valueOrNull, 'app');
    expect(lines(startup.warnings), ['warning /settings/work cadence.required work: no unit of work is set']);
  });

  test('a Fail also has the warnings, in the sequence of the checks', () {
    final startup = StartupIssues()
      ..setting('work', const Required(), 'no unit of work is set', severity: .warning)
      ..route('GetProduct', const Required(), 'the route needs an authenticator');
    expect(lines(startup.finish(() => 'app').issuesOrNull!), [
      'warning /settings/work cadence.required work: no unit of work is set',
      'error /routes/GetProduct cadence.required GetProduct: the route needs an authenticator',
    ]);
    expect(startup.warnings, hasLength(1));
  });

  test('addAll keeps the issues of the route table with the other issues', () {
    final startup = StartupIssues();
    final table = RouteTable.build([route('A', '/a/:id'), route('B', '/a/:other'), route('C', 'c')]);
    startup
      ..addAll([...?table.issuesOrNull])
      ..setting('authenticator', const Required(), 'no authenticator is set');
    expect(
      [for (final issue in startup.issues) (issue.hint! as Because).reason],
      [
        'B: the route A has the same method and path.',
        'C: The template must start with "/".',
        'authenticator: no authenticator is set',
      ],
    );
  });

  test('collectStartupIssues gives the issues that the check adds, in sequence', () {
    final issues = collectStartupIssues(
      (startup) => startup
        ..route('A', const Required(), 'one')
        ..setting('work', const Required(), 'two', severity: .warning),
    );
    expect([for (final issue in issues) (issue.hint! as Because).reason], ['A: one', 'work: two']);
    expect(issues.last.severity, Severity.warning);
  });

  test('collectStartupIssues gives no issue for a check that adds none', () {
    expect(collectStartupIssues((_) {}), isEmpty);
  });
}
