import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

typedef Expect = (String, int, IssueSource, Map<String, Object?>);

void main() {
  final kinds = <IssueKind, Expect>{
    const Malformed('json', offset: 12): ('cadence.malformed', 400, IssueSource.body, {'format': 'json', 'offset': 12}),
    const Malformed('cbor'): ('cadence.malformed', 400, IssueSource.body, {'format': 'cbor'}),
    const PayloadTooLarge(1024): ('cadence.payload_too_large', 413, IssueSource.body, {'limit': 1024}),
    const ResponseTooLarge(6291456): ('cadence.response_too_large', 413, IssueSource.internal, {'limit': 6291456}),
    const UnsupportedMediaType('text/plain', ['application/json']): (
      'cadence.unsupported_media_type',
      415,
      IssueSource.header,
      {
        'received': 'text/plain',
        'supported': ['application/json'],
      },
    ),
    const NotAcceptable('text/html', ['application/json']): (
      'cadence.not_acceptable',
      406,
      IssueSource.header,
      {
        'accept': 'text/html',
        'available': ['application/json'],
      },
    ),
    const NotImplemented('PROPFIND'): ('cadence.not_implemented', 501, IssueSource.internal, {'method': 'PROPFIND'}),
    const MethodNotAllowed('DELETE', ['GET', 'HEAD']): (
      'cadence.method_not_allowed',
      405,
      IssueSource.resource,
      {
        'method': 'DELETE',
        'allowed': ['GET', 'HEAD'],
      },
    ),
    const AuthenticationRequired(scheme: 'Bearer'): (
      'cadence.authentication_required',
      401,
      IssueSource.auth,
      {'scheme': 'Bearer'},
    ),
    const AuthenticationInvalid('expired'): ('cadence.authentication_invalid', 401, IssueSource.auth, {}),
    const IdentityUnresolvable(): ('cadence.identity_unresolvable', 403, IssueSource.auth, {}),
    const InsufficientUserAuthentication(Duration(minutes: 10)): (
      'cadence.insufficient_user_authentication',
      401,
      IssueSource.auth,
      {'maxAge': 600},
    ),
    const InsufficientScope(['refunds:write'], ['refunds:read']): (
      'cadence.insufficient_scope',
      403,
      IssueSource.auth,
      {
        'required': ['refunds:write'],
        'granted': ['refunds:read'],
      },
    ),
    const Forbidden(permission: 'refunds.create'): (
      'cadence.forbidden',
      403,
      IssueSource.auth,
      {'permission': 'refunds.create'},
    ),
    const PaymentRequired(feature: 'refunds_api', plan: 'pro'): (
      'cadence.payment_required',
      402,
      IssueSource.auth,
      {'feature': 'refunds_api', 'plan': 'pro'},
    ),
    const CrossSiteRequest(site: 'cross-site'): (
      'cadence.cross_site_request',
      403,
      IssueSource.auth,
      {'site': 'cross-site'},
    ),
    const NotFound('product', id: 'prd_1'): (
      'cadence.not_found',
      404,
      IssueSource.resource,
      {'resource': 'product', 'id': 'prd_1'},
    ),
    const NotFound('shop'): ('cadence.not_found', 404, IssueSource.resource, {'resource': 'shop'}),
    const Gone('product', id: 'prd_1'): (
      'cadence.gone',
      410,
      IssueSource.resource,
      {'resource': 'product', 'id': 'prd_1'},
    ),
    const Conflict(reason: 'concurrent_update'): (
      'cadence.conflict',
      409,
      IssueSource.resource,
      {'reason': 'concurrent_update'},
    ),
    const Conflict(): ('cadence.conflict', 409, IssueSource.resource, {}),
    const PreconditionRequired('If-Match'): (
      'cadence.precondition_required',
      428,
      IssueSource.resource,
      {'header': 'If-Match'},
    ),
    const PreconditionFailed('If-Match'): (
      'cadence.precondition_failed',
      412,
      IssueSource.resource,
      {'header': 'If-Match'},
    ),
    const IdempotencyInProgress(): ('cadence.idempotency_in_progress', 409, IssueSource.resource, {}),
    const IdempotencyKeyReused(): ('cadence.idempotency_key_reused', 422, IssueSource.resource, {}),
    const UpstreamFailed('payments', cause: 'secret', upstreamStatus: 500): (
      'cadence.upstream_failed',
      502,
      IssueSource.upstream,
      {'service': 'payments', 'upstreamStatus': 500},
    ),
    const UpstreamTimedOut('images'): ('cadence.upstream_timeout', 504, IssueSource.upstream, {'service': 'images'}),
    const UpstreamUnavailable('rates', retryAfter: Duration(milliseconds: 1500)): (
      'cadence.upstream_unavailable',
      503,
      IssueSource.upstream,
      {'service': 'rates', 'retryAfter': 2},
    ),
    const UpstreamUnavailable('rates'): (
      'cadence.upstream_unavailable',
      503,
      IssueSource.upstream,
      {'service': 'rates'},
    ),
    const DeadlineExceeded(): ('cadence.deadline_exceeded', 504, IssueSource.upstream, {}),
    const Unavailable(retryAfter: Duration(seconds: 30)): (
      'cadence.unavailable',
      503,
      IssueSource.internal,
      {'retryAfter': 30},
    ),
    const Unavailable(): ('cadence.unavailable', 503, IssueSource.internal, {}),
  };

  group('every HTTP and system kind', () {
    for (final MapEntry(key: kind, value: (code, status, source, params)) in kinds.entries) {
      test('$code ${kind.params}', () {
        expect(kind.code, code);
        expect(kind.status, status);
        expect(kind.defaultSource, source);
        expect(kind.params, params);
        expect(kind.visibility, Visibility.public);
      });
    }
  });

  test('the waits in the params round up to whole seconds, as the header Retry-After does', () {
    expect(const Unavailable(retryAfter: Duration(milliseconds: 1500)).params, {'retryAfter': 2});
    expect(const Unavailable(retryAfter: Duration(milliseconds: 400)).params, {'retryAfter': 1});
    expect(const Unavailable().params, isEmpty);
    const limited = RateLimited(
      policy: 'p',
      limit: 1,
      window: Duration(milliseconds: 500),
      retryAfter: Duration(milliseconds: 200),
    );
    expect(limited.params, containsPair('window', 'PT1S'));
    expect(limited.params, containsPair('retryAfter', 1));
  });

  test('every framework code is unique', () {
    final infos = <IssueInfo<IssueKind>>[
      Unexpected.info,
      Required.info,
      UnknownField.info,
      TypeMismatch.info,
      NullNotAllowed.info,
      TooSmall.info,
      TooLarge.info,
      NotMultipleOf.info,
      InvalidFormat.info,
      NotOneOf.info,
      NoVariantMatched.info,
      DuplicateItem.info,
      Inconsistent.info,
      Malformed.info,
      PayloadTooLarge.info,
      ResponseTooLarge.info,
      UnsupportedMediaType.info,
      NotAcceptable.info,
      NotImplemented.info,
      MethodNotAllowed.info,
      AuthenticationRequired.info,
      AuthenticationInvalid.info,
      IdentityUnresolvable.info,
      InsufficientUserAuthentication.info,
      InsufficientScope.info,
      Forbidden.info,
      PaymentRequired.info,
      CrossSiteRequest.info,
      NotFound.info,
      Gone.info,
      Conflict.info,
      PreconditionRequired.info,
      PreconditionFailed.info,
      IdempotencyInProgress.info,
      IdempotencyKeyReused.info,
      UpstreamFailed.info,
      UpstreamTimedOut.info,
      UpstreamUnavailable.info,
      DeadlineExceeded.info,
      Unavailable.info,
      VersionRequired.info,
      UnsupportedVersion.info,
      VersionConflict.info,
      VersionRetired.info,
      ContractViolation.info,
      WorkClosed.info,
      WorkMismatch.info,
      UnregisteredEffect.info,
      Internal.info,
    ];
    expect(infos.map((i) => i.code).toSet(), hasLength(infos.length));
  });

  group('secrets stay out of the params', () {
    test('AuthenticationInvalid keeps its reason only in the kind', () {
      const kind = AuthenticationInvalid('signature');
      expect(kind.reason, 'signature');
      expect(kind.params, isEmpty);
    });

    test('UpstreamFailed keeps its cause only in the kind', () {
      const kind = UpstreamFailed('payments', cause: 'token=abc');
      expect(kind.cause, 'token=abc');
      expect(kind.params.values, isNot(contains('token=abc')));
    });
  });

  group('pointer', () {
    test('an access, resource, upstream or system issue has no pointer', () {
      for (final kind in const <IssueKind>[
        Forbidden(),
        NotFound('product'),
        UpstreamTimedOut('images'),
        Unavailable(),
      ]) {
        expect(Issue(kind).pointer, isNull, reason: kind.code);
      }
    });

    test('a resource issue can point at the body field that caused it', () {
      expect(Issue(const Conflict(reason: 'sku_taken'), at: IssuePath.body / 'sku').pointer, '/body/sku');
    });

    test('a transport issue points at its part of the request', () {
      expect(Issue(const PayloadTooLarge(10)).pointer, '/body');
      expect(Issue(const NotAcceptable('text/html', []), at: IssuePath.header / 'accept').pointer, '/header/accept');
    });
  });
}
