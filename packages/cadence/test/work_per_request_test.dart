import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// A transaction in memory, with its number.
final class MemoryTx {
  const MemoryTx(this.number);
  final int number;
}

/// The root of the process. It is not a `Deps`, so the app must bind the request dependencies.
final class Root {
  final log = <String>[];
  var count = 0;
  bool down = false;
  bool failRollback = false;
}

/// The request dependencies, bound to one transaction.
final class Deps {
  const Deps(this.root, this.tx);
  final Root root;
  final MemoryTx tx;
}

/// A unit of work in memory. It logs each begin and each rollback in the log of the [root].
UnitOfWork<Root, Deps> memoryWork(Root root) => TransactionUnitOfWork<Root, Deps, MemoryTx>(
  begin: (root) async {
    if (root.down) return Fail(Issues.single(const Unavailable()));
    final tx = MemoryTx(++root.count);
    root.log.add('begin#${tx.number}');
    return Pass(tx);
  },
  bind: Deps.new,
  commit: (tx) async => Checked.ok,
  rollback: (tx) async {
    root.log.add('rollback#${tx.number}');
    return root.failRollback ? Fail(Issues.single(const Unavailable())) : Checked.ok;
  },
);

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule(pattern: r'^n', patternName: 'note_id'));
  return r.build(() => id());
}

/// Logs the transaction that it got. The id `throws` makes the handler throw.
final class NoteHandler extends ActionHandler<String> {
  NoteHandler(this.deps);
  final Deps deps;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    deps.root.log.add('handle on tx#${deps.tx.number}');
    if (incoming == 'nthrows') throw StateError('broken');
    return const Reply.noContent();
  }
}

final class LogInterceptor implements Interceptor<Root> {
  const LogInterceptor();

  @override
  Future<RawResponse> intercept(Exchange<Root> exchange, Next<Root> next) {
    exchange.root.log.add('intercept');
    return next(exchange);
  }
}

App<Root, Deps> appWith(Root root, {List<String>? logs}) => App.build<Root, Deps>(
  routes: [
    const Route.of(
      Endpoint<String>(
        name: 'GetNote',
        method: HttpMethod.get,
        path: '/notes/:id',
        incoming: RequestContract<String>(name: 'IncomingGetNote', read: readId),
        authentication: Authentication.none,
        responses: {},
      ),
      NoteHandler.new,
    ),
  ],
  root: root,
  work: memoryWork(root),
  interceptors: const [LogInterceptor()],
  observability: Observability(logs: LogPolicy.json(write: logs?.add ?? (_) {}, summary: false)),
).valueOrNull!;

RawRequest get(String path, [String requestId = 'req_1']) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: RequestMeta(requestId: requestId, source: 'test'),
);

List<String> workSteps(DecisionTrace trace) => [
  for (final step in trace.steps.whereType<WorkEvent>()) '${step.kind.name}${step.issues == null ? '' : ' failed'}',
];

void main() {
  late Root root;
  setUp(() => root = Root());

  test('App.build accepts a root that is not a D if the app has a unit of work', () {
    expect(appWith(root).work, isNotNull);
  });

  test('the work begins after the interceptors, and the handler gets the bound dependencies', () async {
    final handled = await appWith(root).handle(get('/notes/n1'));
    expect(handled.response.status, 204);
    expect(root.log, ['intercept', 'begin#1', 'handle on tx#1', 'rollback#1']);
    expect(handled.trace.workId, 'req_1');
    expect(workSteps(handled.trace), ['begin', 'rollback']);
  });

  test('each request gets its own work', () async {
    final app = appWith(root);
    final first = await app.handle(get('/notes/n1', 'req_1'));
    final second = await app.handle(get('/notes/n2', 'req_2'));
    expect((first.trace.workId, second.trace.workId), ('req_1', 'req_2'));
    expect(root.log.where((line) => line.startsWith('handle')), ['handle on tx#1', 'handle on tx#2']);
  });

  test('a request that fails to parse also begins a work and rolls it back', () async {
    final handled = await appWith(root).handle(get('/notes/x1'));
    expect(handled.response.status, 400);
    expect(root.log, ['intercept', 'begin#1', 'rollback#1']);
  });

  test('a request with no route gets no work', () async {
    final handled = await appWith(root).handle(get('/orders/1'));
    expect(handled.response.status, 404);
    expect(root.log, isEmpty);
    expect(handled.trace.workId, isNull);
    expect(workSteps(handled.trace), isEmpty);
  });

  test('if the work does not begin, the response is 503 and the handler does not run', () async {
    root.down = true;
    final handled = await appWith(root).handle(get('/notes/n1'));
    expect(handled.response.status, 503);
    expect(handled.trace.terminalNode, Node.isServiceAvailable);
    expect(workSteps(handled.trace), ['begin failed']);
    expect(root.log, ['intercept']);
  });

  test('if the handler throws, the work rolls back and the safety net gives 500', () async {
    final handled = await appWith(root).handle(get('/notes/nthrows'));
    expect(handled.response.status, 500);
    expect(root.log, ['intercept', 'begin#1', 'handle on tx#1', 'rollback#1']);
    expect(workSteps(handled.trace), ['begin', 'rollback']);
  });

  test('a failed rollback goes to the log, and the response does not change', () async {
    root.failRollback = true;
    final logs = <String>[];
    final handled = await appWith(root, logs: logs).handle(get('/notes/n1'));
    expect(handled.response.status, 204);
    expect(workSteps(handled.trace), ['begin', 'rollback failed']);
    expect(logs.single, allOf(contains('did not roll back'), contains('"workId":"req_1"')));
  });

  test('the trace Data has the work id and the work steps', () async {
    final data = (await appWith(root).handle(get('/notes/n1'))).trace.toData();
    expect(data['workId'], 'req_1');
    final steps = [for (final step in data['steps']! as List) step as Map];
    expect(steps.where((step) => step['type'] == 'work').map((step) => step['kind']), ['begin', 'rollback']);
  });
}
