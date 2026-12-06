import 'dart:convert' hide JsonCodec;
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// The root of the process: the log, and the failures to give.
final class Root {
  final log = <String>[];
  var count = 0;

  /// The number of commits that fail as a concurrent update.
  var conflicts = 0;

  /// The number of handler calls that get a concurrent update from the store.
  var storeConflicts = 0;

  /// A commit failure that is not a concurrent update, or `null`.
  IssueKind? commitFailure;
}

/// The request dependencies, bound to one transaction.
final class Deps {
  const Deps(this.root, this.tx);
  final Root root;
  final int? tx;
}

/// An effect of the request.
final class Noted {
  const Noted(this.text);
  final String text;
}

const concurrentUpdate = Conflict(reason: 'concurrent_update');

UnitOfWork<Root, Deps> memoryWork({RetryPolicy retry = const RetryPolicy(backoff: Backoff.none())}) =>
    TransactionUnitOfWork<Root, Deps, int>(
      begin: (root, _) async {
        root.log.add('begin#${++root.count}');
        return Pass(root.count);
      },
      bind: (root, tx, work) => Deps(root, tx),
      commit: (tx) async => Checked.ok,
      rollback: (tx) async => Checked.ok,
      unbound: (root) => Deps(root, null),
      retry: retry,
    );

/// A unit of work whose commit fails as the root tells. The [root] is the same root as the app.
UnitOfWork<Root, Deps> failingWork(Root root, {RetryPolicy retry = const RetryPolicy(backoff: Backoff.none())}) =>
    TransactionUnitOfWork<Root, Deps, int>(
      begin: (root, _) async {
        root.log.add('begin#${++root.count}');
        return Pass(root.count);
      },
      bind: (root, tx, work) => Deps(root, tx),
      commit: (tx) async {
        if (root.commitFailure case final kind?) return Fail(Issues.single(kind));
        if (root.conflicts > 0) {
          root.conflicts--;
          root.log.add('commit#$tx conflict');
          return Fail(Issues.single(concurrentUpdate));
        }
        root.log.add('commit#$tx');
        return Checked.ok;
      },
      rollback: (tx) async {
        root.log.add('rollback#$tx');
        return Checked.ok;
      },
      unbound: (root) => Deps(root, null),
      retry: retry,
    );

Checked<String> readText(ObjectReader f) {
  final text = f.required('text', const TextRule());
  return f.build(() => text.value);
}

Checked<String> readNote(RequestReader r) {
  final body = r.body(const ObjectRule(readText));
  return r.build(() => body.value);
}

/// Logs the text and its transaction, notes it and records `Noted`. A store conflict gives a 409.
final class NoteHandler extends ActionHandler<String> {
  NoteHandler(this.deps);
  final Deps deps;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final root = deps.root;
    root.log.add('handle $incoming on tx#${deps.tx}');
    ctx
      ..note('note.text', incoming)
      ..effects.record(Noted(incoming));
    if (root.storeConflicts > 0) {
      root.storeConflicts--;
      return Reply.fail(concurrentUpdate);
    }
    return const Reply.noContent();
  }
}

App<Root, Deps> appWith(Root root, UnitOfWork<Root, Deps> work, {RateLimits rateLimits = const RateLimits()}) =>
    App.build<Root, Deps>(
      routes: [
        const Route.of(
          Endpoint<String>(
            name: 'CreateNote',
            method: HttpMethod.post,
            path: '/notes',
            incoming: RequestContract<String>(name: 'IncomingCreateNote', read: readNote, body: .required),
            authentication: .none,
            idempotency: Idempotency.notApplicable(reason: 'a test'),
            responses: {},
          ),
          NoteHandler.new,
        ),
      ],
      root: root,
      work: work,
      rateLimits: rateLimits,
      effects: EffectHandling(
        registry: EffectRegistry<Deps>([
          EffectRoute.afterCommit<Noted, Deps>(
            handle: (effect, ctx, deps) async {
              deps.root.log.add('deliver ${effect.text}');
              return Checked.ok;
            },
          ),
        ]),
      ),
      observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
    ).valueOrNull!;

/// A `POST /notes` with a body that the engine can read one time only.
RawRequest post(String text) => RawRequest(
  method: HttpMethod.post,
  uri: Uri.parse('/notes'),
  headers: Headers.of({'content-type': 'application/json'}),
  body: RequestBody.stream(Stream.value(utf8.encode('{"text":"$text"}'))),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

Future<Handled> send(App<Root, Deps> app, String text) async {
  final handled = await app.handle(post(text));
  await handled.afterResponse?.call();
  return handled;
}

/// The values of the notes with the [key] in the [trace].
List<Object?> notes(DecisionTrace trace, String key) =>
    trace.steps.whereType<NoteRecorded>().where((step) => step.key == key).map((step) => step.value).toList();

/// Builds an app with a route that always gives a 409 with the reason `sku_taken`.
App<Root, Deps> takenApp(Root root) => App.build<Root, Deps>(
  routes: [
    Route.of(
      const Endpoint<String>(
        name: 'CreateNote',
        method: HttpMethod.post,
        path: '/notes',
        incoming: RequestContract<String>(name: 'IncomingCreateNote', read: readNote, body: .required),
        authentication: .none,
        idempotency: Idempotency.notApplicable(reason: 'a test'),
        responses: {},
      ),
      (deps) => _Taken(deps),
    ),
  ],
  root: root,
  work: memoryWork(),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

void main() {
  group('Backoff', () {
    test('doubles the wait from first to max', () {
      const backoff = Backoff.exponential(
        first: Duration(milliseconds: 20),
        max: Duration(milliseconds: 100),
        jitter: false,
      );
      expect([1, 2, 3, 4, 5].map((retry) => backoff.delay(retry).inMilliseconds), [20, 40, 80, 100, 100]);
    });

    test('with jitter, each wait is between half the delay and the delay', () {
      const backoff = Backoff.exponential(first: Duration(milliseconds: 40), max: Duration(seconds: 1));
      final random = Random(7);
      final delays = List.generate(50, (_) => backoff.delay(2, random: random).inMicroseconds);
      expect(delays, everyElement(inInclusiveRange(40000, 80000)));
    });

    for (final (retry, full) in [(1, 1), (2, 2), (3, 4), (4, 6), (5, 6)]) {
      test('with jitter, the delay of retry $retry of more than 2^32 microseconds does not throw', () {
        const backoff = Backoff.exponential(first: Duration(hours: 1), max: Duration(hours: 6));
        expect(backoff.delay(retry, random: Random(7)).inMinutes, inInclusiveRange(full * 30, full * 60));
      });
    }

    test('none does not wait', () {
      expect(const Backoff.none().delay(3), Duration.zero);
    });
  });

  test('RetryPolicy counts a maximum below 1 as 1 attempt', () {
    expect(const RetryPolicy(maxAttempts: 0).attempts, 1);
    expect(const RetryPolicy().attempts, 3);
    expect(const RetryPolicy.none().attempts, 1);
    expect(memoryWork().retry.attempts, 3);
    expect(const UnitOfWork<Root, Deps>.none(reason: 'test').retry.attempts, 1);
  });

  group('a concurrent update', () {
    late Root root;
    setUp(() => root = Root());

    test('at commit runs the whole request again, which reads the body again and commits once', () async {
      root.conflicts = 1;
      final handled = await send(appWith(root, failingWork(root)), 'hello');
      expect(handled.response.status, 204);
      expect(root.log, [
        'begin#1',
        'handle hello on tx#1',
        'commit#1 conflict',
        'begin#2',
        'handle hello on tx#2',
        'commit#2',
        'deliver hello',
      ]);
      expect(handled.trace.attempts, 2);
      expect(notes(handled.trace, 'work.retry'), [1]);
      expect(notes(handled.trace, 'note.text'), ['hello', 'hello'], reason: 'the trace lists each attempt');
    });

    test('counts a late rate limit one time, also when the request runs again', () async {
      root.conflicts = 1;
      final app = appWith(
        root,
        failingWork(root),
        rateLimits: RateLimits(
          defaults: const [RateLimit.byRequest('per-body', _oneKey, 5, per: Duration(minutes: 1))],
          store: InMemoryRateLimitStore(),
        ),
      );
      final handled = await send(app, 'hello');
      expect(handled.response.status, 204);
      expect(handled.trace.attempts, 2);
      expect(handled.response.headers.values('ratelimit-policy'), ['"per-body";q=5;w=60']);
      expect(handled.response.headers.first('ratelimit'), startsWith('"per-body";r=4;'));
    });

    test('from a store, as a 409 of the handler, rolls back and runs the request again', () async {
      root.storeConflicts = 2;
      final handled = await send(appWith(root, failingWork(root)), 'hi');
      expect(handled.response.status, 204);
      expect(root.log.where((line) => line.startsWith('rollback')), ['rollback#1', 'rollback#2']);
      expect(root.log.where((line) => line.startsWith('deliver')), ['deliver hi'], reason: 'one attempt commits');
      expect(handled.trace.attempts, 3);
    });

    group('when the attempts run out', () {
      Future<Handled> exhaust() {
        root.conflicts = 5;
        final work = failingWork(
          root,
          retry: const RetryPolicy(
            backoff: Backoff.exponential(first: Duration(milliseconds: 1), max: Duration(milliseconds: 2)),
          ),
        );
        return send(appWith(root, work), 'x');
      }

      test('gives 409 with Retry-After at settle', () async {
        final handled = await exhaust();
        expect(handled.response.status, 409);
        expect(handled.response.headers.first('Retry-After'), '1');
        expect(handled.trace.terminalNode, Node.settle);
      });

      test('gives the issue concurrent_update', () async {
        final issue = (await exhaust()).trace.steps.whereType<NodeVisited>().last.issues!.single;
        expect(issue.code, 'cadence.conflict');
        expect(issue.params, {'reason': 'concurrent_update'});
      });

      test('ran three attempts, and delivered nothing', () async {
        final handled = await exhaust();
        expect(handled.trace.attempts, 3);
        expect(notes(handled.trace, 'work.retry'), [1, 2]);
        expect(root.log.where((line) => line.startsWith('deliver')), isEmpty);
        expect(root.conflicts, 2);
      });
    });

    test('a retry policy of one attempt does not run the request again', () async {
      root.conflicts = 1;
      final handled = await send(appWith(root, failingWork(root, retry: const RetryPolicy.none())), 'x');
      expect(handled.response.status, 409);
      expect(handled.trace.attempts, 1);
    });
  });

  test('another commit failure gives a 500, and the request does not run again', () async {
    final root = Root()..commitFailure = const Unavailable();
    final handled = await send(appWith(root, failingWork(root)), 'x');
    expect(handled.response.status, 500);
    expect(handled.trace.attempts, 1);
    expect(root.log.where((line) => line.startsWith('begin')), ['begin#1']);
  });

  test('a 409 with another reason does not run the request again', () async {
    final handled = await send(takenApp(Root()), 'x');
    expect(handled.response.status, 409);
    expect(handled.trace.attempts, 1);
  });
}

final class _Taken extends ActionHandler<String> {
  _Taken(this.deps);
  final Deps deps;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.fail(const Conflict(reason: 'sku_taken'));
}

String? _oneKey(RequestParts parts) => 'one';
