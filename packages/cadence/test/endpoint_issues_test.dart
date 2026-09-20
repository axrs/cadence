import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<Object?> readNothing(RequestReader r) => r.build(() => null);

Endpoint<Object?> endpoint({
  BodyRule body = BodyRule.none,
  Authentication authentication = Authentication.none,
  Access access = Access.none,
  Preconditions preconditions = Preconditions.none,
  Idempotency idempotency = Idempotency.none,
}) => Endpoint<Object?>(
  name: 'Example',
  method: HttpMethod.post,
  path: '/examples',
  incoming: RequestContract<Object?>(name: 'IncomingExample', read: readNothing, body: body),
  authentication: authentication,
  access: access,
  preconditions: preconditions,
  idempotency: idempotency,
  responses: const {},
);

/// The codes of the implied issues of [declared], minus the issues that each endpoint has.
Set<String> extra(Endpoint<Object?> declared) => {
  for (final info in declared.impliedIssues.difference(endpoint().impliedIssues)) info.code,
};

void main() {
  test('each endpoint has the validation kinds, 406, 500 and 503', () {
    final implied = endpoint().impliedIssues;
    expect(implied, containsAll(<IssueInfo>[Required.info, TypeMismatch.info, UnknownField.info, TooManyIssues.info]));
    expect(implied, containsAll(<IssueInfo>[NotAcceptable.info, Internal.info, Unavailable.info]));
    expect({for (final info in implied) info.status}, {400, 406, 500, 503});
    expect(implied, hasLength(17));
  });

  test('a body adds 400 Malformed, 413 and 415', () {
    final codes = {'cadence.malformed', 'cadence.payload_too_large', 'cadence.unsupported_media_type'};
    expect(extra(endpoint(body: BodyRule.required)), codes);
    expect(extra(endpoint(body: BodyRule.optional)), codes);
  });

  test('authentication adds 401 and 403, and scopes add InsufficientScope', () {
    final codes = {
      'cadence.authentication_required',
      'cadence.authentication_invalid',
      'cadence.identity_unresolvable',
    };
    expect(extra(endpoint(authentication: Authentication.required)), codes);
    expect(extra(endpoint(authentication: Authentication.optional)), codes);
    expect(
      extra(
        endpoint(
          authentication: Authentication.required,
          access: const Access(scopes: {'products:write'}),
        ),
      ),
      {...codes, 'cadence.insufficient_scope'},
    );
  });

  test('a feature adds 402 PaymentRequired', () {
    expect(extra(endpoint(access: const Access(feature: 'refunds'))), {'cadence.payment_required'});
  });

  test('preconditions add 412 and 428', () {
    expect(extra(endpoint(preconditions: Preconditions.ifMatchRequired)), {
      'cadence.precondition_failed',
      'cadence.precondition_required',
    });
  });

  test('idempotency that is required or optional adds 409 and 422', () {
    final codes = {'cadence.idempotency_in_progress', 'cadence.idempotency_key_reused'};
    expect(extra(endpoint(idempotency: const Idempotency.required())), codes);
    expect(extra(endpoint(idempotency: const Idempotency.optional())), codes);
    expect(extra(endpoint(idempotency: const Idempotency.notApplicable(reason: 'reads only'))), isEmpty);
  });

  test('the declared issues of the endpoint are not in the implied issues', () {
    const declared = Endpoint<Object?>(
      name: 'Example',
      method: HttpMethod.get,
      path: '/examples',
      incoming: RequestContract<Object?>(name: 'IncomingExample', read: readNothing),
      authentication: Authentication.none,
      responses: {},
      issues: {Forbidden.info},
    );
    expect(declared.impliedIssues, isNot(contains(Forbidden.info)));
  });
}
