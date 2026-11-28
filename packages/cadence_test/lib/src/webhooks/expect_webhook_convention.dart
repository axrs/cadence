/// One check of the whole webhook convention of an endpoint.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';

import '../issue_matchers.dart';
import '../mk_app.dart';
import '../mk_request.dart';
import '../response_matchers.dart';
import 'mk_webhook.dart';

/// Checks that the webhook [endpoint] of the [app] keeps the webhook convention.
///
/// The [signer] signs each delivery as the provider does. The [sample] is an event of a type that the handler
/// processes. The helper gives each delivery a new event id, except in step 6. The steps are:
///
/// 1. A delivery with no signature gives `401`.
/// 2. A delivery signed with a wrong secret gives `401`.
/// 3. A delivery with a body that changed after the signature gives `401`.
/// 4. If the signature has a time, a signature 10 minutes old gives `401`.
/// 5. A correct delivery gives `202`, and the handler records one effect, for example a job.
/// 6. The same delivery again gives `202` with `Idempotent-Replayed: true`, and records no effect. If the signature
///    has a time, the helper signs the same event again at a later time, as a provider does on a retry. Thus a
///    `ReplayWindow` does not refuse it.
/// 7. An event of an unknown type gives `202`, and records no effect.
/// 8. An event with an unknown extra field gives `202`.
/// 9. A delivery with a bearer token of a user, and no signature, gives `401`.
/// 10. If you give the [rotatedSecret], a delivery signed with it gives `202`.
///
/// If a step fails, the test fails, and the message names the step.
///
/// ```dart
/// test('the whole convention', () => expectWebhookConvention(
///   app,
///   stripeWebhook,
///   signer: MkWebhook.stripe(clock: app.clock),
///   sample: StripeSamples.paymentIntentSucceeded(),
/// ));
/// ```
Future<void> expectWebhookConvention<D>(
  MkApp<D> app,
  Endpoint<Object?> endpoint, {
  required MkWebhook signer,
  required Map<String, Object?> sample,
  String? rotatedSecret,
}) async {
  final path = endpoint.path;
  MkRequest signed(Map<String, Object?> event, {String? secret, DateTime? at}) =>
      signer.sign(event, path: path, secret: secret, at: at);
  final unauthorized = allOf(hasStatus(401), hasIssue(source: IssueSource.auth));

  MkRequest unsigned(Map<String, Object?> event) =>
      .post(path).raw(utf8.encode(jsonEncode(event))).contentType('application/json');

  // Step 1: no signature.
  expect(await app.send(unsigned(signer.withNewId(sample))), unauthorized, reason: 'step 1: no signature gives 401');

  // Step 2: a wrong secret.
  expect(
    await app.send(signed(signer.withNewId(sample), secret: '${signer.secret}_wrong')),
    unauthorized,
    reason: 'step 2: a delivery signed with a wrong secret gives 401',
  );

  // Step 3: a body that changed after the signature.
  final original = signer.withNewId(sample);
  final changed = signed(original).raw(signed({...original, 'mk_changed': true}).bytes!);
  expect(await app.send(changed), unauthorized, reason: 'step 3: a body that changed after the signature gives 401');

  // Step 4: an old signature.
  if (signer.signsTime) {
    final old = signer.clock.now().subtract(const Duration(minutes: 10));
    expect(
      await app.send(signed(signer.withNewId(sample), at: old)),
      unauthorized,
      reason: 'step 4: a signature 10 minutes old gives 401',
    );
  }

  // Step 5: a correct delivery. Each call of `withNewId` gives a new id, so this event is not the event of step 3.
  // ignore: avoid-duplicate-initializers
  final event = signer.withNewId(sample);
  final delivery = signed(event);
  final first = await app.send(delivery);
  expect(first, hasStatus(202), reason: 'step 5: a correct delivery gives 202');
  expect(first.effects, hasLength(1), reason: 'step 5: the handler records one effect, and processes it later');

  // Step 6: the same event again. A provider signs a retry again, at a new time, if the signature has a time.
  final retry = signer.signsTime ? signed(event, at: signer.clock.now().add(const Duration(seconds: 1))) : delivery;
  final again = await app.send(retry);
  expect(again, hasStatus(202), reason: 'step 6: the same delivery again gives 202');
  expect(again, hasHeader('idempotent-replayed', ['true']), reason: 'step 6: the same delivery again is a replay');
  expect(again.effects, isEmpty, reason: 'step 6: the same delivery again records no effect');

  // Step 7: an unknown type.
  final unknown = await app.send(signed(signer.withUnknownType(signer.withNewId(sample))));
  expect(unknown, hasStatus(202), reason: 'step 7: an event of an unknown type gives 202');
  expect(unknown.effects, isEmpty, reason: 'step 7: an event of an unknown type records no effect');

  // Step 8: an unknown extra field.
  expect(
    await app.send(signed({...signer.withNewId(sample), 'mk_extra_field': 1})),
    hasStatus(202),
    reason: 'step 8: an event with an unknown extra field gives 202',
  );

  // Step 9: a user token.
  expect(
    await app.send(unsigned(signer.withNewId(sample)).bearer('mk.user.token')),
    unauthorized,
    reason: 'step 9: a bearer token of a user on the webhook route gives 401',
  );

  // Step 10: the rotated secret.
  if (rotatedSecret != null) {
    expect(
      await app.send(signed(signer.withNewId(sample), secret: rotatedSecret)),
      hasStatus(202),
      reason: 'step 10: a delivery signed with the rotated secret gives 202',
    );
  }
}
