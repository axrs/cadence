/// One check of the whole idempotency contract of an endpoint.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';

import 'issue_matchers.dart';
import 'mk_app.dart';
import 'mk_request.dart';
import 'mk_response.dart';
import 'response_matchers.dart';
import 'trace_matchers.dart';

var _keys = 0;

/// Checks that the [endpoint] of the [app] keeps the idempotency contract. Each endpoint that uses keys must pass.
///
/// Give the [request] and the [mutated] request with no idempotency key. The function adds a new key for each
/// step. The [mutated] request must parse, because a `422` stops the request before the idempotency node. The
/// steps are:
///
/// 1. The [request] gives a `2xx`.
/// 2. The same request with the same key gives the same status and the same Data, with
///    `Idempotent-Replayed: true`. The handler does not run again.
/// 3. If the app has another codec, the same request with that codec in `Accept` gives the same Data.
/// 4. The [mutated] request with the same key gives `422` with `IdempotencyKeyReused`.
/// 5. Two requests with one new key at the same time: one request claims the key. Each other request gets a replay
///    or `409` with `IdempotencyInProgress`. Thus the handler never runs two times for one key.
/// 6. If you give a [failing] request, it gives a `4xx` with a new key. The engine then releases the key, and the
///    [request] with the same key claims it again.
/// 7. If the key is required, the [request] with no key gives `422` at `/header/<name>`.
///
/// The function adds each key to a header. If the key of the endpoint comes from the body, the test fails: the
/// request cannot get a new key. For a webhook, use `expectWebhookConvention` of `cadence_webhooks`.
///
/// If a step fails, the test fails, and the message names the step.
///
/// ```dart
/// test('CreateRefund is idempotent', () => expectIdempotent(
///   app,
///   createRefund,
///   request: refund({'type': 'full'}),
///   mutated: refund({'type': 'full'}, reason: 'lateDelivery'),
/// ));
/// ```
Future<void> expectIdempotent<D>(
  MkApp<D> app,
  Endpoint<Object?> endpoint, {
  required MkRequest request,
  required MkRequest mutated,
  MkRequest? failing,
}) async {
  final declaration = endpoint.idempotency;
  if (!declaration.usesKeys) {
    fail('${endpoint.name} does not use idempotency keys. Its declaration is $declaration.');
  }
  final run = _IdempotencyRun(app, _headerOf(endpoint), request);
  final key = _newKey();
  final first = await run.firstAndReplay(key);
  await run.otherCodec(key, first);
  await run.reused(key, mutated);
  await run.concurrent();
  if (failing != null) await run.released(failing);
  if (declaration.mode == .required) await run.required();
}

/// Gives the name of the header of the idempotency key of the [endpoint], in lower case.
///
/// If the key does not come from a header, the test fails: the function cannot add a new key.
String _headerOf(Endpoint<Object?> endpoint) => switch (endpoint.idempotency.key) {
  HeaderKeySource(:final name) => name.toLowerCase(),
  final source => fail(
    '${endpoint.name} reads its idempotency key from the $source. expectIdempotent adds keys to a header.',
  ),
};

/// Gives a new idempotency key. A fixed width keeps each key different: key 1 and key 10 do not give the same text.
String _newKey() => 'expect-idempotent-${(++_keys).toString().padLeft(6, '0')}';

/// The steps of one `expectIdempotent`.
final class _IdempotencyRun<D> {
  _IdempotencyRun(this.app, this.header, this.request);

  /// The app under test.
  final MkApp<D> app;

  /// The name of the header of the key, in lower case.
  final String header;

  /// The request that gives a `2xx`, with no key.
  final MkRequest request;

  /// Gives the [request] with the [key] in the header of the key.
  MkRequest withKey(MkRequest request, String key) =>
      header == Idempotency.defaultHeader ? request.idempotencyKey(key) : request.header(header, key);

  /// Gives the public [code] of an issue, in the namespace of the app.
  String code(String code) => Problem.publicCode(code, namespace: app.app.namespace);

  /// Steps 1 and 2: sends the first request with the [key], and then a replay of it. Gives the first response.
  Future<MkResponse> firstAndReplay(String key) async {
    final first = await app.send(withKey(request, key));
    expect(first, hasStatus(inInclusiveRange(200, 299)), reason: 'step 1: the first request must give a 2xx');
    // The check sends the same request again.
    // ignore: avoid-duplicate-initializers
    final replay = await app.send(withKey(request, key));
    expect(replay, hasStatus(first.status), reason: 'step 2: a replay gives the status of the first request');
    expect(replay, hasHeader('idempotent-replayed', ['true']), reason: 'step 2: a replay has Idempotent-Replayed');
    expect(
      Data.equals(replay.data, first.data),
      isTrue,
      reason: 'step 2: a replay gives the Data of the first request',
    );
    expect(replay.trace, haltedAt(.checkIdempotency), reason: 'step 2: the handler must not run again');
    return first;
  }

  /// Step 3: if the app has a different codec, a replay with the [key] in that codec gives the Data of the [first].
  Future<void> otherCodec(String key, MkResponse first) async {
    final firstType = first.contentType?.essence;
    final other = app.app.codecs.available.where((type) => type != firstType).firstOrNull;
    if (firstType == null || other == null) return;
    final encoded = await app.send(withKey(request, key).accept(other));
    expect(encoded.contentType?.essence, other, reason: 'step 3: a replay uses the codec of Accept');
    expect(Data.equals(encoded.data, first.data), isTrue, reason: 'step 3: a replay in $other gives the same Data');
  }

  /// Step 4: the [mutated] request with the same [key] gives `422`.
  Future<void> reused(String key, MkRequest mutated) async => expect(
    await app.send(withKey(mutated, key)),
    allOf(hasStatus(422), hasIssue(code: code(IdempotencyKeyReused.info.code))),
    reason: 'step 4: the same key with a different request gives 422',
  );

  /// Step 5: two requests with one new key at the same time. One request claims the key.
  Future<void> concurrent() async {
    final key = _newKey();
    final both = await app.sendConcurrently([withKey(request, key), withKey(request, key)]);
    final claimed = both.where((res) => hasNote('idempotency', 'fresh').matches(res.trace, {})).length;
    expect(claimed, 1, reason: 'step 5: one request, and only one, claims a new key');
    for (final res in both) {
      final replayed = res.headers.first('idempotent-replayed') == 'true';
      final inProgress = res.status == 409 && hasIssue(code: code(IdempotencyInProgress.info.code)).matches(res, {});
      final fresh = hasNote('idempotency', 'fresh').matches(res.trace, {});
      expect(
        fresh || replayed || inProgress,
        isTrue,
        reason: 'step 5: a second request gives a replay or 409, not $res',
      );
    }
  }

  /// Step 6: the [failing] request gives a `4xx` with a new key. Then the [request] with that key claims it again.
  Future<void> released(MkRequest failing) async {
    final key = _newKey();
    expect(
      await app.send(withKey(failing, key)),
      hasStatus(inInclusiveRange(400, 499)),
      reason: 'step 6: the failing request must give a 4xx',
    );
    expect(
      (await app.send(withKey(request, key))).trace,
      hasNote('idempotency', 'fresh'),
      reason: 'step 6: after a 4xx, the key is free again',
    );
  }

  /// Step 7: the [request] with no key gives `422` at `/header/<name>`.
  Future<void> required() async => expect(
    await app.send(request),
    allOf(hasStatus(422), hasIssue(code: code(const Required().code), pointer: '/header/$header')),
    reason: 'step 7: a request with no key gives 422',
  );
}
