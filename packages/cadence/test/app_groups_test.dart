import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The dependencies of the routes that need them.
final class _Deps {
  final store = FakeIdempotencyStore();
  final outbox = FakeOutboxStore();
  final jobs = FakeJobStore();
  final log = <String>[];
}

/// An effect of the test.
final class _Purged {
  const _Purged();
}

Endpoint<Object?> _endpoint(String name) => Endpoint<Object?>.get(
  '/${name.toLowerCase()}',
  name: name,
  incoming: RequestContract<Object?>(name: 'Incoming$name', read: (r) => r.build(() => null)),
  authentication: .none,
  responses: const {204: ResponseSpec.empty()},
);

/// Sends a `GET` of [path] to the [app], runs the work after the response, and gives the status.
Future<int> _status(App<Object?, Object?> app, String path) async {
  final handled = await app.handle(
    RawRequest(
      method: HttpMethod.get,
      uri: Uri.parse(path),
      headers: const Headers.empty(),
      body: RequestBody.empty(),
      meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
    ),
  );
  await handled.afterResponse?.call();
  return handled.response.status;
}

void main() {
  group('when Dart infers the type of the dependencies as Object?', () {
    // A route that needs nothing has the dependencies `Object?`, so Dart infers `D = Object?` for the app. Each group
    // still has the functions of `_Deps`.
    late _Deps deps;
    late App<Object?, Object?> app;
    setUp(() {
      deps = _Deps();
      final built = App.build(
        routes: [
          Route<Object?, _Deps>.handle(_endpoint('Typed'), (_, ctx, deps) async {
            deps.log.add('typed');
            ctx.effects.record(const _Purged());
            return const Reply.noContent();
          }),
          Route<Object?, Object?>.handle(_endpoint('Health'), (_, _, _) async => const Reply.noContent()),
        ],
        root: deps,
        work: const UnitOfWork<_Deps, Object?>.none(reason: 'a test'),
        idempotency: IdempotencyKeys(store: (_Deps deps) => deps.store),
        effects: EffectHandling(
          registry: EffectRegistry<_Deps>([
            EffectRoute.afterCommit<_Purged, _Deps>(
              handle: (_, _, deps) async {
                deps.log.add('purged');
                return Checked.ok;
              },
            ),
          ]),
          outbox: (_Deps deps) => deps.outbox,
        ),
        jobs: Jobs(store: (_Deps deps) => deps.jobs),
      );
      app = expectPass(built);
    });

    test('App.build reads the store of the jobs', () {
      expect(app.jobStore!(deps), same(deps.jobs));
    });

    test('App.build serves each route, and delivers the effects with the dependencies', () async {
      expect(await _status(app, '/typed'), 204);
      expect(await _status(app, '/health'), 204);
      expect(deps.log, ['typed', 'purged']);
    });
  });

  group('when the static type of a typed app is App<Object?, Object?>', () {
    // `cadence invoke` and `LambdaRuntime.answer` hold the app with this type.
    late _Deps deps;
    late App<Object?, Object?> wide;
    setUp(() {
      deps = _Deps();
      wide = expectPass(
        App.build<_Deps, _Deps>(
          routes: [Route<Object?, _Deps>.handle(_endpoint('Typed'), (_, _, _) async => const Reply.noContent())],
          root: deps,
          work: const UnitOfWork<_Deps, _Deps>.none(reason: 'a test'),
          unbound: (root) => root,
          effects: EffectHandling(outbox: (_Deps deps) => deps.outbox),
          jobs: Jobs(store: (_Deps deps) => deps.jobs),
          operations: (deps) => InMemoryOperationStore(),
        ),
      );
    });

    test('JobRunner.of reads the outbox, the job store, the operations and the dependencies', () {
      final runner = JobRunner.of(wide);
      expect(runner.store!(deps), same(deps.jobs));
      expect(runner.outbox!(deps), same(deps.outbox));
      expect(runner.unbound!(deps), same(deps));
      expect(runner.operationsBuilder, isNotNull);
    });

    test('OutboxRelay.of reads the outbox', () {
      expect(OutboxRelay.of(wide), isPass());
    });

    test('a reader gives an error that names the setting, if the dependencies have another type', () {
      expect(
        () => wide.outboxOf<Object?>()!('not deps'),
        throwsA(isA<StateError>().having((e) => e.message, 'message', contains('effects.outbox'))),
      );
    });
  });

  test('App.build gives a startup issue, and does not throw, if the root is wider than the root of the work', () {
    // A root from the configuration can have the static type `Object?`.
    final built = App.build<Object?, String>(
      routes: [Route<Object?, String>.handle(_endpoint('Typed'), (_, _, _) async => const Reply.noContent())],
      root: 'shop',
      work: FakeUnitOfWork<String>(),
    );
    expect(built, isFail());
    final issue = built.issuesOrNull!.single;
    expect(issue.kind, isA<Inconsistent>());
    expect('${issue.at}', contains('work'));
  });

  test('App.build passes with the types of the work', () {
    expect(
      App.build<String, String>(
        routes: [Route<Object?, String>.handle(_endpoint('Typed'), (_, _, _) async => const Reply.noContent())],
        root: 'shop',
        work: FakeUnitOfWork<String>(),
      ),
      isPass(),
    );
  });

  group('a group function', () {
    final deps = _Deps();
    final idempotency = IdempotencyKeys(store: (_Deps deps) => deps.store).storeOf<Object?>()!;
    final outbox = EffectHandling<_Deps>(outbox: (deps) => deps.outbox).outboxOf<Object?>()!;
    final jobs = Jobs(store: (_Deps deps) => deps.jobs).storeOf<Object?>()!;

    test('of the right type gives the store', () {
      expect(idempotency(deps), same(deps.store));
      expect(outbox(deps), same(deps.outbox));
      expect(jobs(deps), same(deps.jobs));
    });

    for (final (setting, call) in [
      ('idempotency.store', () => idempotency('a text')),
      ('effects.outbox', () => outbox('a text')),
      ('jobs.store', () => jobs('a text')),
    ]) {
      test('$setting of another type gives an error that names the setting and the two types', () {
        expect(
          call,
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              allOf(contains('`$setting`'), contains('`_Deps`'), contains('`String`')),
            ),
          ),
        );
      });
    }
  });

  test('IdempotencyKeys has a const default with nothing set', () {
    const idempotency = IdempotencyKeys<String>();
    expect(idempotency.store, isNull);
    expect(idempotency.policy.acceptBareToken, const IdempotencyPolicy().acceptBareToken);
  });

  test('EffectHandling has a const default with no routes, no outbox and a relay', () {
    const effects = EffectHandling<String>();
    expect(effects.registry.routes, isEmpty);
    expect(effects.outbox, isNull);
    expect(effects.relay, isNotNull);
  });

  test('Jobs has a const default with no jobs and no store', () {
    const jobs = Jobs<String>();
    expect(jobs.registry.jobs, isEmpty);
    expect(jobs.store, isNull);
  });

  test('Languages has a const default of English only', () {
    const languages = Languages();
    expect(languages.messages, isA<EnglishIssueMessages>());
    expect(languages.others, isEmpty);
    expect(languages.defaultLanguage, 'en');
  });

  test('a group keeps the values that it gets', () {
    final store = FakeIdempotencyStore();
    final idempotency = IdempotencyKeys<FakeIdempotencyStore>(store: (deps) => deps);
    expect(idempotency.store!(store), same(store));
    const effects = EffectHandling<String>(relay: null);
    expect(effects.relay, isNull);
    const languages = Languages(defaultLanguage: 'de', others: {'en': EnglishIssueMessages()});
    expect(languages.defaultLanguage, 'de');
    expect(languages.others.keys, ['en']);
  });
}
