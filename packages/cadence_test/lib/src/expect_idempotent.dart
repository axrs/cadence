/// One check of the whole idempotency contract of an endpoint.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';

import 'issue_matchers.dart';
import 'mk_app.dart';
import 'mk_request.dart';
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
/// 3. If the app has an other codec, the same request with that codec in `Accept` gives the same Data.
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
  final String header;
  switch (declaration.key) {
    case HeaderKeySource(:final name):
      header = name.toLowerCase();
    case final source:
      fail('${endpoint.name} reads its idempotency key from the $source. expectIdempotent adds keys to a header.');
  }
  MkRequest withKey(MkRequest request, String key) =>
      header == Idempotency.defaultHeader ? request.idempotencyKey(key) : request.header(header, key);
  // The response has the public codes, in the namespace of the app.
  String code(String code) => Problem.publicCode(code, namespace: app.app.namespace);
  // A fixed width keeps each key different: key 1 and key 10 must not give the same text.
  String newKey() => 'expect-idempotent-${(++_keys).toString().padLeft(6, '0')}';

  // Steps 1 and 2: the first request, and a replay of it.
  final key = newKey();
  final first = await app.send(withKey(request, key));
  expect(first, hasStatus(inInclusiveRange(200, 299)), reason: 'step 1: the first request must give a 2xx');
  // The check sends the same request again.
  // ignore: avoid-duplicate-initializers
  final replay = await app.send(withKey(request, key));
  expect(replay, hasStatus(first.status), reason: 'step 2: a replay gives the status of the first request');
  expect(replay, hasHeader('idempotent-replayed', ['true']), reason: 'step 2: a replay has Idempotent-Replayed');
  expect(Data.equals(replay.data, first.data), isTrue, reason: 'step 2: a replay gives the Data of the first request');
  expect(replay.trace, haltedAt(.checkIdempotency), reason: 'step 2: the handler must not run again');

  // Step 3: a replay in an other format.
  final firstType = first.contentType?.essence;
  final other = app.app.codecs.available.where((type) => type != firstType).firstOrNull;
  if (firstType != null && other != null) {
    final encoded = await app.send(withKey(request, key).accept(other));
    expect(encoded.contentType?.essence, other, reason: 'step 3: a replay uses the codec of Accept');
    expect(Data.equals(encoded.data, first.data), isTrue, reason: 'step 3: a replay in $other gives the same Data');
  }

  // Step 4: the same key with a different request.
  expect(
    await app.send(withKey(mutated, key)),
    allOf(hasStatus(422), hasIssue(code: code(IdempotencyKeyReused.info.code))),
    reason: 'step 4: the same key with a different request gives 422',
  );

  // Step 5: two requests with one key at the same time.
  // Each check needs a new key.
  // ignore: avoid-duplicate-initializers
  final concurrentKey = newKey();
  final both = await app.sendConcurrently([withKey(request, concurrentKey), withKey(request, concurrentKey)]);
  final claimed = both.where((res) => hasNote('idempotency', 'fresh').matches(res.trace, {})).length;
  expect(claimed, 1, reason: 'step 5: one request, and only one, claims a new key');
  for (final res in both) {
    final replayed = res.headers.first('idempotent-replayed') == 'true';
    final inProgress = res.status == 409 && hasIssue(code: code(IdempotencyInProgress.info.code)).matches(res, {});
    final fresh = hasNote('idempotency', 'fresh').matches(res.trace, {});
    expect(fresh || replayed || inProgress, isTrue, reason: 'step 5: a second request gives a replay or 409, not $res');
  }

  // Step 6: a failure releases the key.
  if (failing != null) {
    // Each check needs a new key.
    // ignore: avoid-duplicate-initializers
    final failingKey = newKey();
    expect(
      await app.send(withKey(failing, failingKey)),
      hasStatus(inInclusiveRange(400, 499)),
      reason: 'step 6: the failing request must give a 4xx',
    );
    expect(
      (await app.send(withKey(request, failingKey))).trace,
      hasNote('idempotency', 'fresh'),
      reason: 'step 6: after a 4xx, the key is free again',
    );
  }

  // Step 7: a required key.
  if (declaration.mode == .required) {
    expect(
      await app.send(request),
      allOf(hasStatus(422), hasIssue(code: code(const Required().code), pointer: '/header/$header')),
      reason: 'step 7: a request with no key gives 422',
    );
  }
}
