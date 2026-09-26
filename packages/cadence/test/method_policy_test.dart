import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

/// Answers `204`.
final class NoteHandler extends ActionHandler<String> {
  const NoteHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

/// A unit of work whose transaction is the [WorkOptions] that it began with.
final work = TransactionUnitOfWork<String, String, WorkOptions>(
  begin: (root, options) async => Pass(options),
  bind: (root, options, work) => root,
  commit: (_) async => Checked.ok,
  rollback: (_) async => Checked.ok,
);

Route<String, String> route(
  HttpMethod method, {
  String name = 'Note',
  WorkOptions? options,
  String? writesBecause,
}) => Route.of(
  Endpoint<String>(
    name: name,
    method: method,
    path: '/${name.toLowerCase()}',
    incoming: const RequestContract<String>(name: 'IncomingNote', read: readNothing),
    authentication: Authentication.none,
    idempotency: const Idempotency.notApplicable(reason: 'a test'),
    responses: const {204: ResponseSpec.empty()},
  ),
  (_) => const NoteHandler(),
  work: options,
  writesBecause: writesBecause,
);

Checked<App<String, String>> build(
  List<Route<Object?, String>> routes, {
  MethodPolicy methods = const MethodPolicy.strict(),
  WorkOptions workDefaults = const WorkOptions(),
  UnitOfWork<String, String>? unit,
}) => App.build<String, String>(
  routes: routes,
  root: 'root',
  work: unit ?? work,
  workDefaults: workDefaults,
  methods: methods,
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
);

/// The names of the routes in the issues of [built].
List<String> failed(Checked<App<String, String>> built) => [
  for (final issue in built.issuesOrNull ?? const <Issue>[])
    if (issue.kind == const Inconsistent(['method', 'work.readOnly'], 'safe_method_writes')) issue.at.pointer,
];

const writes = WorkOptions(readOnly: false);

void main() {
  test('the safe methods are GET, HEAD, QUERY and OPTIONS', () {
    expect(MethodPolicy.safeMethods, {HttpMethod.get, HttpMethod.head, HttpMethod.query, HttpMethod.options});
    expect(const MethodPolicy().readOnlySafeMethods, isFalse);
    expect(const MethodPolicy.strict().readOnlySafeMethods, isTrue);
  });

  test('the strict policy lists each route of a safe method that writes', () {
    final built = build([
      route(HttpMethod.get, name: 'GetNote', options: writes),
      route(HttpMethod.query, name: 'SearchNotes', options: writes),
      route(HttpMethod.post, name: 'SaveNote', options: writes),
      route(HttpMethod.head, name: 'HeadNote'),
    ]);
    expect(failed(built), ['/routes/GetNote', '/routes/SearchNotes']);
    expect(
      '${built.issuesOrNull!.first.hint}',
      contains('a GET route is safe, so MethodPolicy.strict keeps its work read-only, but the route sets'),
    );
  });

  test('the strict policy also finds readOnly: false in the defaults of the app', () {
    final built = build([route(HttpMethod.get, name: 'GetNote')], workDefaults: writes);
    expect(failed(built), ['/routes/GetNote']);
    expect('${built.issuesOrNull!.first.hint}', contains('App.build(workDefaults:) sets readOnly: false'));
    expect(
      build([route(HttpMethod.get, options: const WorkOptions(readOnly: true))], workDefaults: writes),
      isA<Pass<App<String, String>>>(),
    );
  });

  test('a route with a reason, a route with no work, and an app with no work pass', () {
    expect(build([route(HttpMethod.get, options: writes, writesBecause: 'it records the view')]), isA<Pass<Object?>>());
    expect(
      build([route(HttpMethod.get, options: const WorkOptions(scope: WorkScope.none, readOnly: false))]),
      isA<Pass<Object?>>(),
    );
    expect(
      build([route(HttpMethod.get, options: writes)], unit: const UnitOfWork.none(reason: 'no store')),
      isA<Pass<Object?>>(),
    );
  });

  test('the default policy has no rule', () {
    expect(build([route(HttpMethod.get, options: writes)], methods: const MethodPolicy()), isA<Pass<Object?>>());
  });
}
