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

  /// The options of each begin, in sequence.
  final options = <WorkOptions>[];

  /// The dependencies that the request `ncapture` kept, for a later request.
  Deps? captured;

  /// The results of the store calls that a request did not await.
  final late = <Checked<void>>[];
}

/// The request dependencies, bound to one transaction. [save] is a store call that checks the work.
final class Deps {
  const Deps(this.root, this.tx, this.work);
  final Root root;
  final MemoryTx tx;
  final Work<Deps> work;

  /// Logs the save of [what], if the work accepts the call.
  Checked<void> save(String what) => work.check().map((_) => root.log.add('save $what on tx#${tx.number}'));
}

/// A unit of work in memory. It logs each begin, commit and rollback in the log of the [root].
UnitOfWork<Root, Deps> memoryWork(Root root) => TransactionUnitOfWork<Root, Deps, MemoryTx>(
  begin: (root, options) async {
    root.options.add(options);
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
  final id = r.path('id', const TextRule(maxLength: 64, pattern: r'^n', patternName: 'note_id'));
  return r.build(() => id.value);
}

/// Logs the transaction that it got. The ids change what the handler does:
///
/// - `nthrows`: throws.
/// - `nmissing`: gives a 404.
/// - `nsave`: saves with its own dependencies.
/// - `nleak`: saves after the request, and does not await the save.
/// - `ncapture`: keeps its dependencies in the root.
/// - `nreuse`: saves with the dependencies that `ncapture` kept.
final class NoteHandler extends ActionHandler<String> {
  NoteHandler(this.deps);
  final Deps deps;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    deps.root.log.add('handle on tx#${deps.tx.number}');
    if (incoming == 'nthrows') throw StateError('broken');
    if (incoming == 'nmissing') return Reply.fail(NotFound('note', id: incoming));
    final saved = switch (incoming) {
      'nsave' => deps.save('note'),
      'nreuse' => deps.root.captured!.save('note'),
      _ => Checked.ok,
    };
    if (saved case Fail(:final issues)) return Reply.reject(issues);
    if (incoming == 'ncapture') deps.root.captured = deps;
    if (incoming == 'nleak') {
      // The test checks that this late call fails. Thus the future is not awaited.
      // ignore: discarded_futures
      Future<void>.delayed(const Duration(milliseconds: 5), () => deps.root.late.add(deps.save('late')));
    }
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

App<Root, Deps> appWith(
  Root root, {
  List<String>? logs,
  CommitWhen? commitWhen,
  CommitWhen? routeCommitWhen,
  WorkOptions workDefaults = const WorkOptions(),
  WorkOptions? routeWork,
}) => App.build<Root, Deps>(
  routes: [
    Route.of(
      const Endpoint<String>(
        name: 'GetNote',
        method: HttpMethod.get,
        path: '/notes/:id',
        incoming: RequestContract<String>(name: 'IncomingGetNote', read: readId),
        authentication: .none,
        responses: {},
        issues: {NotFound.info},
      ),
      NoteHandler.new,
      commitWhen: routeCommitWhen,
      work: routeWork,
    ),
  ],
  root: root,
  work: memoryWork(root),
  workDefaults: workDefaults,
  commitWhen: commitWhen,
  interceptors: const [LogInterceptor()],
  observability: Observability(logs: LogPolicy.json(write: logs?.add ?? (_) {}, summary: false)),
).valueOrNull!;

RawRequest get(String path, [String requestId = 'req_1', DateTime? deadline]) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: RequestMeta(requestId: RequestId(requestId), source: 'test', deadline: deadline),
);

List<String> workSteps(DecisionTrace trace) => [
  for (final step in trace.steps.whereType<WorkEvent>()) '${step.kind.name}${step.issues == null ? '' : ' failed'}',
];
