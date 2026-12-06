import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

const _key = '8e03978e-40d5-43e8-bc93-6894a57f9324';

Checked<int> _readAmount(RequestReader r) {
  final body = r.body(const ObjectRule(_amount));
  return r.build(() => body.value);
}

Checked<int> _amount(ObjectReader f) {
  final amount = f.required('amount', const Integer(min: 1));
  return f.build(() => amount.value);
}

Object? _same(int amount) => amount;

/// The outgoing contract of a refund: the amount.
const _refund = Contract<int>(name: 'OutgoingRefund', schema: Integer(min: 1), toData: _same);

Endpoint<int> _endpoint(String name, Idempotency idempotency) => Endpoint<int>(
  name: name,
  method: HttpMethod.post,
  path: '/${name.toLowerCase()}',
  incoming: const RequestContract<int>(name: 'IncomingAmount', read: _readAmount, body: .required),
  authentication: .required,
  idempotency: idempotency,
  responses: const {
    200: ResponseSpec.empty(),
    201: ResponseSpec.of(_refund, headers: {'location', 'x-refund'}),
  },
);

/// A handler that counts its calls. The amount chooses the reply:
///
/// - `13`: `404`.
/// - `7`: `200` with a `RawPayload`.
/// - Else: `201` with the amount, `Location`, and the headers `x-refund` and `x-other`.
///
/// If [gate] is not `null`, the handler waits for it first.
final class _Counting extends ActionHandler<int> {
  _Counting(this.calls, [this.gate]);

  final List<int> calls;
  final Future<void>? gate;

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async {
    calls.add(incoming);
    await gate;
    return switch (incoming) {
      13 => Reply.reject(Issues.single(const NotFound('order', id: 'ord_13'))),
      7 => const Reply.ok(RawPayload(EncodedBody.bytes([1, 2], contentType: 'application/octet-stream'))),
      _ => Reply.created(
        _refund.of(incoming),
        location: Uri.parse('/refunds/$incoming'),
        headers: const Headers.empty().add('x-refund', 'yes').add('x-other', 'no'),
      ),
    };
  }
}

/// A store that fails each completion, and passes the other calls to the [inner] store.
final class _FailingComplete implements IdempotencyStore {
  _FailingComplete(this.inner);

  final IdempotencyStore inner;

  @override
  Future<Checked<IdempotencyClaim>> claim(IdempotencyScopedKey key, String fingerprint, {required Duration lease}) =>
      inner.claim(key, fingerprint, lease: lease);

  @override
  Future<Checked<void>> complete(
    IdempotencyScopedKey key,
    StoredResponse response, {
    required Duration retention,
  }) async => Fail(Issues.single(const Unavailable()));

  @override
  Future<Checked<void>> release(IdempotencyScopedKey key) => inner.release(key);
}

void main() {
  late MkClock clock;
  late FakeIdempotencyStore store;
  late FakeUnitOfWork<String> work;
  late List<int> calls;
  Completer<void>? gate;

  setUp(() {
    clock = MkClock(DateTime.utc(2026, 12, 7));
    store = FakeIdempotencyStore(clock: clock);
    work = FakeUnitOfWork<String>();
    calls = [];
    gate = null;
  });

  App<String, String> app({
    Authenticator<String>? authenticator,
    IdempotencyStore? override,
    CommitWhen? commitWhen,
    VersionPolicy versions = const VersionPolicy.single(),
  }) => App.build<String, String>(
    routes: [
      for (final (name, idempotency) in [
        ('Refund', const Idempotency.required()),
        ('Optional', const Idempotency.optional()),
        ('Plain', const Idempotency.notApplicable(reason: 'test')),
      ])
        Route<int, String>.of(_endpoint(name, idempotency), (_) => _Counting(calls, gate?.future)),
    ],
    root: 'root',
    work: work,
    commitWhen: commitWhen,
    authenticator: authenticator ?? MkAuthenticator<String>.as('usr_1', subject: 'usr_1'),
    idempotency: IdempotencyKeys(store: (_) => override ?? store),
    versions: versions,
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  ).valueOrNull!;

  Future<MkResponse> send(
    App<String, String> app, {
    String path = '/refund',
    int amount = 5,
    // Most tests use the default key. Some tests give `null`, so the request has no key.
    // ignore: avoid-always-null-parameters
    String? key = _key,
  }) async {
    final request = MkRequest.post(path, data: {'amount': amount}).idempotencyKey(key);
    final handled = await app.handle(request.toRaw(codecs: app.codecs).valueOrNull!);
    return MkResponse.read(handled, codecs: app.codecs);
  }

  // The scope of the caller: the issuer of `MkAuthenticator`, no tenant, and the subject.
  const scoped = IdempotencyScopedKey(subject: '["mk",null,"usr_1"]', endpoint: 'Refund', key: _key);

  group('check_idempotency', () {
    test('a fresh key claims the key, and the handler runs', () async {
      final res = await send(app());

      expect(res, hasStatus(201));
      expect(res.trace, allOf(hasNote('idempotency', 'fresh'), visited([.checkIdempotency, .handle])));
      expect(calls, [5]);
    });

    test('the commit of a fresh key completes the key in the same work', () async {
      final res = await send(app());

      expect(res.trace, hasNote('idempotency.settle', 'completed'));
      expect(store.log, ['claim $_key fresh', 'complete $_key 201']);
      expect(work.log, ['begin#1', 'commit#1']);
    });

    test('a retry replays the stored response, with Idempotent-Replayed', () async {
      final a = app();
      final first = await send(a);

      final replay = await send(a);

      expect(replay, allOf(hasStatus(201), hasData(5), hasHeader('idempotent-replayed', ['true'])));
      expect(replay, hasHeader('location', first.headers.values('location')));
      expect(replay.contentType?.essence, 'application/json');
    });

    test('a retry halts at check_idempotency, and the handler does not run again', () async {
      final a = app();
      await send(a);

      final replay = await send(a);

      expect(replay.trace, allOf(hasNote('idempotency', 'replay'), haltedAt(.checkIdempotency)));
      expect(calls, [5]);
    });

    test('the store keeps Location, the declared headers and no other header', () async {
      await send(app());
      final headers = store.stored(scoped)!.headers;
      expect(headers.first('location'), '/refunds/5');
      expect(headers.first('x-refund'), 'yes');
      expect(headers.contains('x-other'), isFalse);
      expect(headers.contains('x-request-id'), isFalse);
    });

    test('a key that a running request holds is 409 IdempotencyInProgress with Retry-After: 1', () async {
      final a = app();
      gate = Completer<void>();
      final running = send(a);
      await Future<void>.delayed(.zero);
      final res = await send(a);
      gate!.complete();
      await running;
      expect(res, hasStatus(409));
      expect(res, hasIssue(code: 'cadence.idempotency_in_progress', pointer: '/header/idempotency-key'));
      expect(res, hasHeader('retry-after', ['1']));
    });

    test('a request that holds the key ends, and the handler runs one time', () async {
      final a = app();
      gate = Completer<void>();
      final running = send(a);
      await Future<void>.delayed(.zero);
      await send(a);
      gate!.complete();
      expect(await running, hasStatus(201));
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

    test('the same key and body with another API version is 422 IdempotencyKeyReused', () async {
      final a = app(
        versions: VersionPolicy(
          scheme: .major,
          versions: [
            VersionInfo(const ApiVersion.major(1), released: DateTime.utc(2026)),
            VersionInfo(const ApiVersion.major(2), released: DateTime.utc(2026)),
          ],
        ),
      );
      expect(await send(a, path: '/v1/refund'), hasStatus(201));
      final res = await send(a, path: '/v2/refund');
      expect(res, hasStatus(422));
      expect(res, hasIssue(code: 'cadence.idempotency_key_reused', pointer: '/header/idempotency-key'));
      expect(calls, [5], reason: 'the handler ran one time');
    });

    test('a failure of the store is the response, and the handler does not run', () async {
      store.failNext(Issues.single(const Unavailable()));
      final res = await send(app());
      expect(res, hasStatus(503));
      expect(res.trace, haltedAt(.checkIdempotency));
      expect(calls, isEmpty);
    });

    test('the subject is part of the key: another caller with the same key is fresh', () async {
      await send(app());
      final other = await send(app(authenticator: MkAuthenticator<String>.as('usr_2', subject: 'usr_2')));
      expect(other, hasStatus(201));
      expect(calls, [5, 5]);
    });

    test('an optional key with no header, or an endpoint with no keys, skips the node', () async {
      expect(await send(app(), path: '/optional', key: null), hasStatus(201));
      expect(await send(app(), path: '/plain', key: null), hasStatus(201));
      expect(store.log, isEmpty);
    });
  });

  group('settle', () {
    test('a 4xx rolls back and releases the key, so the same key can run again', () async {
      final a = app();
      expect(await send(a, amount: 13), hasStatus(404));
      expect(store.log, ['claim $_key fresh', 'release $_key']);
      expect(await send(a, amount: 5), hasStatus(201));
      expect(calls, [13, 5]);
    });

    test('a non-2xx that the policy commits releases the key in the work', () async {
      final res = await send(app(commitWhen: (_) => true), amount: 13);
      expect(res, hasStatus(404));
      expect(res.trace, hasNote('idempotency.settle', 'released'));
      expect(store.log, ['claim $_key fresh', 'release $_key']);
      expect(work.log, ['begin#1', 'commit#1']);
    });

    test('a 2xx with a RawPayload is not stored: the key is released', () async {
      final a = app();
      expect(await send(a, amount: 7), hasStatus(200));
      expect(store.log, ['claim $_key fresh', 'release $_key']);
      expect(await send(a, amount: 7), hasStatus(200));
      expect(calls, [7, 7]);
    });

    test('if the completion fails, the response is 500, the work rolls back, and the key is released', () async {
      final res = await send(app(override: _FailingComplete(store)));
      expect(res, hasStatus(500));
      expect(work.log, ['begin#1', 'rollback#1']);
      expect(store.log, ['claim $_key fresh', 'release $_key']);
    });

    test('if the commit fails, the key is released', () async {
      work.failNextCommit();
      final res = await send(app());
      expect(res, hasStatus(500));
      expect(store.log.last, 'release $_key');
    });

    test('a concurrent update runs the request again, and the retry claims the key again', () async {
      work.failNextCommitAsRetryable();
      final res = await send(app());
      expect(res, hasStatus(201));
      expect(res.trace, hasNote('work.retry', 1));
      expect(calls, [5, 5]);
      expect(store.stored(scoped), isNotNull);
    });
  });
}
