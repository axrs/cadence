import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/test_issue.dart';

Issues issuesOf(List<IssueKind> kinds) =>
    Issues.of(Issue(kinds.first), rest: [for (final k in kinds.skip(1)) Issue(k)]);

const required = Required();
const tooSmall = TooSmall(Bound(measure: .length, limit: 1));
const unauthenticated = AuthenticationRequired(scheme: 'Bearer');
const noScope = InsufficientScope(['a'], []);
const forbidden = Forbidden(permission: 'refunds.create');
const notMember = NotFound('shop');
const unpaid = PaymentRequired(feature: 'refunds_api');
const conflict = Conflict(reason: 'sku_taken');

void main() {
  group('one issue gives the status of its kind', () {
    final cases = <IssueKind, int>{
      required: 422,
      const Malformed('json'): 400,
      const PayloadTooLarge(10): 413,
      const UnsupportedMediaType(null, []): 415,
      const NotAcceptable('text/html', []): 406,
      const NotImplemented('PROPFIND'): 501,
      const MethodNotAllowed('DELETE', ['GET']): 405,
      unauthenticated: 401,
      noScope: 403,
      forbidden: 403,
      unpaid: 402,
      notMember: 404,
      const Gone('product'): 410,
      conflict: 409,
      const PreconditionRequired('If-Match'): 428,
      const PreconditionFailed('If-Match'): 412,
      const IdempotencyKeyReused(): 422,
      const UpstreamFailed('payments'): 502,
      const UpstreamTimedOut('images'): 504,
      const Unavailable(): 503,
      const UpstreamUnavailable('rates'): 503,
      const TestIssue('shop.sku_taken', status: 409): 409,
      const TestIssue('shop.rate_limited', status: 429): 429,
      const Internal(): 500,
    };
    for (final MapEntry(key: kind, value: status) in cases.entries) {
      test('${kind.code} → $status', () => expect(issuesOf([kind]).status, status));
    }
  });

  group('the earliest node of the decision diagram wins', () {
    final cases = <String, (List<IssueKind>, int)>{
      '503 before everything': ([required, unauthenticated, const Unavailable()], 503),
      '401 before 400': ([required, unauthenticated], 401),
      '403 for the scope before 413': ([const PayloadTooLarge(10), noScope], 403),
      '413 before 415': ([const UnsupportedMediaType(null, []), const PayloadTooLarge(10)], 413),
      '415 before 400': ([required, const UnsupportedMediaType(null, [])], 415),
      '422 before 428': ([const PreconditionRequired('If-Match'), tooSmall], 422),
      '400 before 428': ([const PreconditionRequired('If-Match'), const Malformed('json')], 400),
      '428 before 403': ([forbidden, const PreconditionRequired('If-Match')], 428),
      '403 before 402': ([unpaid, forbidden], 403),
      'a non-member gets 404, not 402': ([unpaid, notMember], 404),
      '405 before 401': (
        [
          unauthenticated,
          const MethodNotAllowed('DELETE', ['GET']),
        ],
        405,
      ),
      '402 before 406': ([const NotAcceptable('text/html', []), unpaid], 402),
      '406 before the idempotency kinds': ([const IdempotencyInProgress(), const NotAcceptable('x', [])], 406),
      'the idempotency kinds before 410': ([const Gone('order'), const IdempotencyKeyReused()], 422),
      '410 before 412': ([const PreconditionFailed('If-Match'), const Gone('order')], 410),
      '412 before 409': ([conflict, const PreconditionFailed('If-Match')], 412),
      '409 before 502': ([const UpstreamFailed('payments'), conflict], 409),
      'a domain 409 sorts with Conflict': (
        [const UpstreamTimedOut('x'), const TestIssue('shop.taken', status: 409)],
        409,
      ),
      'a domain 403 sorts with Forbidden': ([unpaid, const TestIssue('shop.self_refund', status: 403)], 403),
      'the first issue wins a tie': ([const TestIssue('shop.a', status: 403), notMember], 403),
    };
    for (final MapEntry(key: name, value: (kinds, status)) in cases.entries) {
      test(name, () => expect(issuesOf(kinds).status, status));
    }
  });

  group('internal issues', () {
    test('make the status 500 whatever else is present', () {
      expect(issuesOf([const Unavailable(), unauthenticated, const WorkClosed()]).status, 500);
    });

    test('give 502 when all of them come from an upstream system', () {
      const upstream = ContractViolation('payments response', direction: .upstream);
      expect(issuesOf([required, upstream]).status, 502);
      expect(issuesOf([upstream, const ContractViolation('row', direction: .row)]).status, 500);
    });

    test('public shows one cadence.internal issue and nothing more', () {
      final public = issuesOf([required, Unexpected(StateError('secret'))]).public;
      expect(public.single.code, 'cadence.internal');
      expect(public.single.visibility, Visibility.public);
      expect(public.single.params, isEmpty);
      expect(public.status, 500);
    });

    test('public keeps issues that are all public', () {
      final issues = issuesOf([required, conflict]);
      expect(issues.public, same(issues));
    });

    test('a client makes Internal again from its params', () {
      expect(Internal.info.fromParams!(const {}).valueOrNull, isA<Internal>());
    });
  });

  group('severity', () {
    test('only errors decide when there is an error', () {
      final issues = Issues.of(Issue(const Unavailable(), severity: .warning), rest: [Issue(conflict)]);
      expect(issues.status, 409);
    });

    test('all issues decide when there is no error', () {
      final issues = Issues.of(
        Issue(conflict, severity: .deprecation),
        rest: [
          Issue(unpaid, severity: .warning),
        ],
      );
      expect(issues.status, 402);
    });
  });

  group('the policy for validation', () {
    test('changes the status of the input validation kinds', () {
      expect(issuesOf([tooSmall]).statusWith(validationStatus: 400), 400);
    });

    test('does not change a malformed body or a domain 422', () {
      expect(issuesOf([const Malformed('json')]).statusWith(validationStatus: 418), 400);
      expect(issuesOf([const TestIssue('shop.bad', status: 422)]).statusWith(validationStatus: 400), 422);
    });

    test('does not change the order', () {
      expect(issuesOf([tooSmall, unauthenticated]).statusWith(validationStatus: 400), 401);
    });
  });
}
