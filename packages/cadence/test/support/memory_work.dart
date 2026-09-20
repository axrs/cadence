/// An app with a unit of work in memory, for the tests of the work of each request and of the settle step.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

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
  bool failCommit = false;
}

/// The request dependencies, bound to one transaction.
final class Deps {
  const Deps(this.root, this.tx);
  final Root root;
  final MemoryTx tx;
}

/// A unit of work in memory. It logs each begin, commit and rollback in the log of the [root].
UnitOfWork<Root, Deps> memoryWork(Root root) => TransactionUnitOfWork<Root, Deps, MemoryTx>(
  begin: (root) async {
    if (root.down) return Fail(Issues.single(const Unavailable()));
    final tx = MemoryTx(++root.count);
    root.log.add('begin#${tx.number}');
    return Pass(tx);
  },
  bind: Deps.new,
  commit: (tx) async {
    root.log.add('commit#${tx.number}');
    return root.failCommit ? Fail(Issues.single(const Unavailable())) : Checked.ok;
  },
  rollback: (tx) async {
    root.log.add('rollback#${tx.number}');
    return root.failRollback ? Fail(Issues.single(const Unavailable())) : Checked.ok;
  },
);

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule(pattern: r'^n', patternName: 'note_id'));
  return r.build(() => id());
}

/// Logs the transaction that it got. The id `nthrows` makes the handler throw, and `nmissing` gives a 404.
final class NoteHandler extends ActionHandler<String> {
  NoteHandler(this.deps);
  final Deps deps;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    deps.root.log.add('handle on tx#${deps.tx.number}');
    if (incoming == 'nthrows') throw StateError('broken');
    if (incoming == 'nmissing') return Reply.fail(NotFound('note', incoming));
    ctx.note('note.read', incoming);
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

App<Root, Deps> appWith(Root root, {List<String>? logs, CommitWhen? commitWhen, CommitWhen? routeCommitWhen}) =>
    App.build<Root, Deps>(
      routes: [
        Route.of(
          const Endpoint<String>(
            name: 'GetNote',
            method: HttpMethod.get,
            path: '/notes/:id',
            incoming: RequestContract<String>(name: 'IncomingGetNote', read: readId),
            authentication: Authentication.none,
            responses: {},
          ),
          NoteHandler.new,
          commitWhen: routeCommitWhen,
        ),
      ],
      root: root,
      work: memoryWork(root),
      commitWhen: commitWhen,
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
