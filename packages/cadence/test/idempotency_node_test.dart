import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

const _key = '8e03978e-40d5-43e8-bc93-6894a57f9324';

Checked<int> _readAmount(RequestReader r) {
  final body = r.body(const ObjectRule(_amount));
  return r.build(() => body());
}

Checked<int> _amount(ObjectReader f) {
  final amount = f.required('amount', const Integer(min: 1));
  return f.build(() => amount());
}

Endpoint<int> _endpoint(String name, Idempotency idempotency) => Endpoint<int>(
  name: name,
  method: HttpMethod.post,
  path: '/${name.toLowerCase()}',
  incoming: const RequestContract<int>(name: 'IncomingAmount', read: _readAmount, body: BodyRule.required),
  authentication: Authentication.optional,
  idempotency: idempotency,
  responses: const {204: ResponseSpec.empty()},
);

/// A handler that counts its calls and answers `204`.
final class _Counting extends ActionHandler<int> {
  _Counting(this.calls);

  final List<int> calls;

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async {
    calls.add(incoming);
    return const Reply.noContent();
  }
}

void main() {
  late MkClock clock;
  late FakeIdempotencyStore store;
  late List<int> calls;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 7));
    store = FakeIdempotencyStore(clock: clock);
    calls = [];
  });

  App<String, String> app({Authenticator<String>? authenticator, bool withStore = true}) => App.build<String, String>(
    routes: [
      for (final (name, idempotency) in [
        ('Refund', const Idempotency.required()),
        ('Optional', const Idempotency.optional()),
        ('Plain', const Idempotency.notApplicable(reason: 'test')),
      ])
        Route<int, String>.of(_endpoint(name, idempotency), (_) => _Counting(calls)),
    ],
    root: 'root',
    work: FakeUnitOfWork<String>(),
    authenticator: authenticator ?? MkAuthenticator<String>.as('usr_1', subject: 'usr_1'),
    idempotency: withStore ? (_) => store : null,
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  ).valueOrNull!;

  Future<MkResponse> send(
    App<String, String> app, {
    String path = '/refund',
    int amount = 5,
    String? key = _key,
  }) async {
    final request = MkRequest.post(path, data: {'amount': amount}).idempotencyKey(key);
    final handled = await app.handle(request.toRaw(codecs: app.codecs).valueOrNull!);
    return MkResponse.read(handled, codecs: app.codecs);
  }

  IdempotencyScopedKey scoped([String endpoint = 'Refund']) =>
      IdempotencyScopedKey(subject: 'usr_1', endpoint: endpoint, key: _key);

  test('a fresh key claims the key in the store, and the handler runs', () async {
    final res = await send(app());
    expect(res, hasStatus(204));
    expect(res.trace, allOf(hasNote('idempotency', 'fresh'), visited([Node.checkIdempotency, Node.handle])));
    expect(calls, [5]);
    expect(store.log, ['claim $_key fresh']);
  });

  test(
    'a completed key with the same request is a replay: the stored response, and the handler does not run',
    () async {
      final a = app();
      expect(await send(a), hasStatus(204));
      // Piece 5 completes the key in the settle step. Here the test completes it.
      await store.complete(
        scoped(),
        const StoredResponse(
          status: 201,
          headers: Headers.empty(),
          data: {'id': 'ref_1'},
          contract: 'OutgoingRefund',
        ),
        retention: const Duration(hours: 24),
      );
      final replay = await send(a);
      expect(replay, allOf(hasStatus(201), hasData({'id': 'ref_1'}), hasHeader('idempotent-replayed', ['true'])));
      expect(replay.contentType?.essence, 'application/json');
      expect(replay.trace, allOf(hasNote('idempotency', 'replay'), haltedAt(Node.checkIdempotency)));
      expect(calls, [5], reason: 'the handler ran only for the first request');
    },
  );

  test('a replay keeps the stored headers', () async {
    final a = app();
    await send(a);
    await store.complete(
      scoped(),
      StoredResponse(status: 201, headers: const Headers.empty().add('location', '/refunds/ref_1')),
      retention: const Duration(hours: 24),
    );
    final replay = await send(a);
    expect(replay, allOf(hasStatus(201), hasHeader('location', ['/refunds/ref_1'])));
  });

  test('a key that a running request holds is 409 IdempotencyInProgress with Retry-After: 1', () async {
    final a = app();
    await send(a);
    final res = await send(a);
    expect(res, hasStatus(409));
    expect(res, hasIssue(code: 'cadence.idempotency_in_progress', pointer: '/header/idempotency-key'));
    expect(res, hasHeader('retry-after', ['1']));
    expect(calls, [5]);
  });

  test('the same key with a different request is 422 IdempotencyKeyReused', () async {
    final a = app();
    await send(a);
    final res = await send(a, amount: 6);
    expect(res, hasStatus(422));
    expect(res, hasIssue(code: 'cadence.idempotency_key_reused', pointer: '/header/idempotency-key'));
    expect(res.headers.contains('retry-after'), isFalse);
    expect(calls, [5]);
  });

  test('a failure of the store is the response, and the handler does not run', () async {
    store.failNext(Issues.single(const Unavailable()));
    final res = await send(app());
    expect(res, hasStatus(503));
    expect(res.trace, haltedAt(Node.checkIdempotency));
    expect(calls, isEmpty);
  });

  test('the subject is part of the key: an other caller with the same key is fresh', () async {
    await send(app());
    final other = await send(app(authenticator: MkAuthenticator<String>.as('usr_2', subject: 'usr_2')));
    expect(other, hasStatus(204));
    expect(calls, [5, 5]);
  });

  test('an optional key with no header skips the node', () async {
    final res = await send(app(), path: '/optional', key: null);
    expect(res, hasStatus(204));
    expect(store.log, isEmpty);
    expect(res.trace, isNot(hasNote('idempotency.skipped')));
  });

  test('an endpoint with no keys skips the node', () async {
    final res = await send(app(), path: '/plain', key: null);
    expect(res, hasStatus(204));
    expect(store.log, isEmpty);
  });

  test('with no store, or with an anonymous caller, the node skips the key and the trace tells why', () async {
    final noStore = await send(app(withStore: false));
    expect(noStore, hasStatus(204));
    expect(noStore.trace, hasNote('idempotency.skipped', 'no_store'));
    final anonymous = await send(app(authenticator: MkAuthenticator<String>.anonymous()));
    expect(anonymous.trace, hasNote('idempotency.skipped', 'anonymous'));
    expect(store.log, isEmpty);
  });
}
