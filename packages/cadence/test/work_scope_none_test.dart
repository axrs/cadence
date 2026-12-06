import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The root of the process. It is not a `Deps`, so the app must make the request dependencies.
final class Root {
  final log = <String>[];
  var count = 0;
}

/// The request dependencies: bound to a transaction, or unbound.
final class Deps {
  const Deps(this.root, this.tx);
  final Root root;

  /// The number of the transaction, or `null` for unbound dependencies.
  final int? tx;
}

/// An effect: an export that finished.
final class Exported {
  const Exported(this.name);
  final String name;
}

UnitOfWork<Root, Deps> memoryWork({bool withUnbound = true}) => TransactionUnitOfWork<Root, Deps, int>(
  begin: (root, _) async {
    root.log.add('begin#${++root.count}');
    return Pass(root.count);
  },
  bind: (root, tx, work) => Deps(root, tx),
  commit: (tx) async => Checked.ok,
  rollback: (tx) async => Checked.ok,
  unbound: withUnbound ? (root) => Deps(root, null) : null,
);

Checked<String> readName(RequestReader r) {
  final name = r.path('name', const TextRule());
  return r.build(() => name.value);
}

/// Logs its dependencies, and records `Exported`. The name `missing` gives a 404.
final class ExportHandler extends ActionHandler<String> {
  ExportHandler(this.deps);
  final Deps deps;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    deps.root.log.add('handle $incoming on ${deps.tx == null ? 'unbound' : 'tx#${deps.tx}'}');
    ctx.effects.record(Exported(incoming));
    if (incoming == 'missing') return Reply.fail(NotFound('export', id: incoming));
    return const Reply.noContent();
  }
}

Route<Object?, Deps> route(
  String name, {
  WorkOptions? work,
  Idempotency idempotency = const Idempotency.notApplicable(reason: 'a test'),
}) => Route.of(
  Endpoint<String>(
    name: name,
    method: HttpMethod.post,
    path: '/${name.toLowerCase()}/:name',
    incoming: const RequestContract<String>(name: 'IncomingExport', read: readName),
    authentication: .none,
    idempotency: idempotency,
    responses: const {},
  ),
  ExportHandler.new,
  work: work,
);

final effects = EffectRegistry<Deps>([
  EffectRoute.afterCommit<Exported, Deps>(
    handle: (effect, ctx, deps) async {
      deps.root.log.add('deliver ${effect.name} on ${deps.tx == null ? 'unbound' : 'tx'}');
      return Checked.ok;
    },
  ),
]);

App<Root, Deps> appWith(Root root, {WorkOptions workDefaults = const WorkOptions()}) => App.build<Root, Deps>(
  routes: [
    route('Export', work: const WorkOptions(scope: .none)),
    route('Note'),
  ],
  root: root,
  work: memoryWork(),
  workDefaults: workDefaults,
  effects: EffectHandling(registry: effects),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

RawRequest post(String path) => RawRequest(
  method: HttpMethod.post,
  uri: Uri.parse(path),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

Future<Handled> send(App<Root, Deps> app, String path) async {
  final handled = await app.handle(post(path));
  await handled.afterResponse?.call();
  return handled;
}

Object? note(DecisionTrace trace, String key) =>
    trace.steps.whereType<NoteRecorded>().where((step) => step.key == key).firstOrNull?.value;

/// Builds an app with a none route, a none route with idempotency and a route with work, with no unbound function.
Checked<App<Root, Deps>> buildNoneRoutes(Root root) => App.build<Root, Deps>(
  routes: [
    route('Export', work: const WorkOptions(scope: .none)),
    route(
      'Pay',
      work: const WorkOptions(scope: .none),
      idempotency: const Idempotency.required(scope: IdempotencyScope.by(_payer, name: 'payer')),
    ),
    route('Note'),
  ],
  root: root,
  work: memoryWork(withUnbound: false),
  idempotency: IdempotencyKeys(store: (_) => FakeIdempotencyStore()),
);

void main() {
  late Root root;
  setUp(() => root = Root());

  test('a route with the scope none begins no work, and gets the unbound dependencies', () async {
    final handled = await send(appWith(root), '/export/orders');
    expect(handled.response.status, 204);
    expect(root.log, ['handle orders on unbound', 'deliver orders on unbound']);
    expect(note(handled.trace, 'work.scope'), 'none');
    expect(note(handled.trace, 'work.options'), isNull);
    expect(handled.trace.workId, isNull);
  });

  test('the other routes of the app still get a work', () async {
    final handled = await send(appWith(root), '/note/n1');
    expect(handled.response.status, 204);
    expect(root.log, ['begin#1', 'handle n1 on tx#1', 'deliver n1 on unbound']);
    expect(note(handled.trace, 'work.scope'), isNull);
  });

  test('the commit policy still decides if the effects of a none route go out', () async {
    final handled = await send(appWith(root), '/export/missing');
    expect(handled.response.status, 404);
    expect(root.log, ['handle missing on unbound']);
    expect(note(handled.trace, 'effects.discarded'), 1);
  });

  test('workDefaults can give the scope none to each route, and a route can take the scope request back', () async {
    final app = App.build<Root, Deps>(
      routes: [
        route('Export'),
        route('Note', work: const WorkOptions(scope: .request)),
      ],
      root: root,
      work: memoryWork(),
      workDefaults: const WorkOptions(scope: .none),
      observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
    ).valueOrNull!;
    await app.handle(post('/export/a'));
    await app.handle(post('/note/b'));
    expect(root.log, ['handle a on unbound', 'begin#1', 'handle b on tx#1']);
  });

  group('App.build', () {
    test('fails for a none route with no unbound function, and for a none route with idempotency', () {
      final issues = buildNoneRoutes(root).issuesOrNull!;
      expect(issues.map((issue) => (issue.pointer, issue.code)), [
        ('/routes/Export', 'cadence.required'),
        ('/routes/Pay', 'cadence.required'),
        ('/routes/Pay', 'cadence.inconsistent'),
      ]);
      expect('${issues.first.hint}', contains('no unbound function'));
    });

    test('accepts a none route if the root is the dependencies', () {
      final built = App.build<Deps, Deps>(
        routes: [route('Export', work: const WorkOptions(scope: .none))],
        root: Deps(root, null),
        work: TransactionUnitOfWork<Deps, Deps, int>(
          begin: (_, _) async => const Pass(1),
          bind: (deps, tx, work) => Deps(deps.root, tx),
          commit: (_) async => Checked.ok,
          rollback: (_) async => Checked.ok,
        ),
      );
      expect(built, isA<Pass<Object?>>());
    });

    test('with UnitOfWork.none, the scope none changes nothing', () {
      final built = App.build<Root, Deps>(
        routes: [route('Export', work: const WorkOptions(scope: .none))],
        root: root,
        work: const UnitOfWork.none(reason: 'no database'),
        unbound: (root) => Deps(root, null),
      );
      expect(built.valueOrNull!.describe().noWork, isEmpty);
    });
  });

  test('the route listing shows the routes with no work', () {
    final listing = appWith(root).describe();
    expect(listing.noWork.map((entry) => entry.endpoint), ['Export']);
    expect('$listing', contains('Routes with no unit of work:\n  POST /export/{name} (work: none)'));
  });

  test('the Data of the route listing gives the work of a none route only', () {
    expect(appWith(root).describe().toData()['routes'], [
      containsPair('work', 'none'),
      isNot(contains('work')),
    ]);
  });
}

String _payer(RequestParts parts) => 'payer';
