import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:test/test.dart';

/// A domain kind with a `fromParams` function.
final class SkuTaken extends DomainIssue {
  const SkuTaken(this.sku);
  final String sku;

  static const info = IssueInfo<SkuTaken>('shop.sku_taken', status: 409, fromParams: _fromParams);

  static Checked<SkuTaken> _fromParams(Map<String, Object?> params) => switch (params['sku']) {
    final String sku => Pass(SkuTaken(sku)),
    _ => Fail(Issues.single(const Required(), at: IssuePath.root / 'sku')),
  };

  @override
  IssueInfo<SkuTaken> get descriptor => info;

  @override
  Map<String, Object?> get params => {'sku': sku};
}

/// One sample of each public kind of cadence, and `cadence.internal`.
final _samples = <IssueKind>[
  const Malformed('json', offset: 12),
  const FieldNotSelectable('cost', ['name', 'price.amount']),
  const PayloadTooLarge(1024),
  const RequestTimedOut(Duration(seconds: 30)),
  const UnsupportedMediaType('text/plain', ['application/json']),
  const NotAcceptable('text/html', ['application/json']),
  const NotImplemented('BREW'),
  const MethodNotAllowed('PATCH', ['GET', 'PUT']),
  const AuthenticationRequired(scheme: 'Bearer'),
  const IdentityUnresolvable(),
  const InsufficientUserAuthentication(Duration(minutes: 5)),
  const InsufficientScope(['orders:write'], ['orders:read']),
  const Forbidden(permission: 'refunds.create', reason: 'own_order'),
  const PaymentRequired(feature: 'refunds', plan: 'pro'),
  const CrossSiteRequest(site: 'cross-site'),
  const RateLimited(policy: 'api', limit: 100, window: Duration(minutes: 1), retryAfter: Duration(seconds: 7)),
  QuotaExceeded(policy: 'monthly', limit: 1000, resetsAt: DateTime.utc(2027)),
  const Required(),
  const UnknownField('colour'),
  const TypeMismatch(expected: .integer, received: .string),
  const NullNotAllowed(),
  const TooSmall(Bound(measure: .length, limit: 3)),
  const TooLarge(Bound(measure: .value, limit: 9.5, inclusive: false)),
  const NotMultipleOf(0.01),
  const InvalidFormat(.email),
  const InvalidFormat(Format.pattern('sku')),
  const NotOneOf(['red', 'blue', 3]),
  const NoVariantMatched(discriminator: 'type'),
  const DuplicateItem(2, by: 'sku'),
  const Inconsistent(['from', 'to'], 'from_before_to'),
  const FileTypeNotAllowed('image/gif', ['image/png']),
  const FileTypeMismatch(declared: 'image/png', sniffed: 'image/gif'),
  const InvalidImage(),
  const TooDeep(32),
  const TooManyIssues(100),
  const InvalidCursor(),
  const CursorMismatch('sort'),
  const CursorExpired(),
  const NotFound('product', id: 'prd_1'),
  const Gone('product'),
  const Conflict(reason: 'concurrent_update'),
  const PreconditionRequired('if-match'),
  const PreconditionFailed('if-match'),
  const IdempotencyInProgress(),
  const IdempotencyKeyReused(),
  const UpstreamFailed('payments', upstreamStatus: 503),
  const UpstreamTimedOut('payments'),
  const UpstreamUnavailable('payments', retryAfter: Duration(seconds: 30)),
  const DeadlineExceeded(),
  const Unavailable(retryAfter: Duration(seconds: 30)),
  const VersionRequired(['header']),
  const UnsupportedVersion(ApiVersion.major(9), [ApiVersion.major(1), ApiVersion.major(2)]),
  const VersionConflict({'header': '1', 'path': '2'}),
  VersionRetired(const ApiVersion.dated(Date(2025, 1, 1)), DateTime.utc(2026, 6)),
  const Internal(),
];

void main() {
  final catalog = IssueCatalog.standard();

  test('each public kind comes back with the same type, code and params after a problem', () {
    for (final kind in _samples) {
      final data = Problem.issueToData(Issue(kind), forClient: true);
      final params = (data['params'] as Map<String, Object?>?) ?? const {};
      final back = catalog.kindOf(data['code']! as String, params, status: kind.status);
      expect(back.runtimeType, kind.runtimeType, reason: kind.code);
      expect(back.params, kind.params, reason: kind.code);
    }
    expect(catalog.kindOf('cadence.authentication_invalid', const {}, status: 401), isA<AuthenticationInvalid>());
  });

  test('the standard catalog knows each public code of cadence', () {
    expect(catalog.codes, containsAll({for (final kind in _samples) kind.code}));
    expect(
      catalog.codes,
      isNot(contains(ContractViolation.info.code)),
      reason: 'an internal kind never leaves the server',
    );
  });

  test('with a namespace, each public kind comes back from the codes of the namespace', () {
    final named = IssueCatalog.standard(namespace: 'acme');
    expect(named.namespace, 'acme');
    for (final kind in _samples) {
      final data = Problem.issueToData(Issue(kind), forClient: true, namespace: 'acme');
      final code = data['code']! as String;
      expect(code, startsWith('acme.'), reason: kind.code);
      final params = (data['params'] as Map<String, Object?>?) ?? const {};
      final back = named.kindOf(code, params, status: kind.status);
      expect(back.runtimeType, kind.runtimeType, reason: code);
      expect(back.code, kind.code, reason: 'the typed kind keeps its own code');
    }
    expect(named.kindOf('cadence.required', const {}, status: 422), isA<UnknownIssue>());
    final shop = named.withDomain([SkuTaken.info]);
    expect(shop.kindOf('shop.sku_taken', const {'sku': 'A-1'}, status: 409), isA<SkuTaken>());
  });

  test('a domain kind comes from its fromParams; an unknown code or wrong params give UnknownIssue', () {
    final shop = catalog.withDomain([SkuTaken.info, Required.info]);
    expect(
      shop.kindOf('shop.sku_taken', const {'sku': 'A-1'}, status: 409),
      isA<SkuTaken>().having((k) => k.sku, 'sku', 'A-1'),
    );
    expect(shop.kindOf('shop.sku_taken', const {'sku': 7}, status: 409), isA<UnknownIssue>());
    expect(
      shop.kindOf('shop.new_code', const {'a': 1}, status: 400),
      UnknownIssue('shop.new_code', const {'a': 1}, status: 400),
    );
    expect(
      shop.kindOf('cadence.required', const {}, status: 422),
      isA<Required>(),
      reason: 'an info with no fromParams keeps the decoder',
    );
    expect(catalog.kindOf('shop.sku_taken', const {'sku': 'A-1'}, status: 409).code, 'shop.sku_taken');
    expect(catalog.kindOf('cadence.not_found', const {'id': 'prd_1'}, status: 404), isA<UnknownIssue>());
  });

  group('ClientIssues', () {
    final issues = Issues.of(
      Issue(const SkuTaken('A-1'), at: IssuePath.body / 'sku'),
      rest: [
        Issue(const TooSmall(Bound(measure: .value, limit: 1)), at: IssuePath.body / 'lines' / 0 / 'quantity'),
        Issue(const Required(), at: IssuePath.body / 'lines' / 1 / 'sku'),
        Issue(const Forbidden(permission: 'products.create')),
      ],
    );

    test('find the issues by kind', () {
      expect(issues.has<SkuTaken>(), isTrue);
      expect(issues.has<NotFound>(), isFalse);
      expect(issues.firstOf<Forbidden>()?.permission, 'products.create');
      expect(issues.firstOf<NotFound>(), isNull);
    });

    test('find the issues by field', () {
      expect(
        [for (final issue in issues.within('/body/lines')) issue.pointer],
        ['/body/lines/0/quantity', '/body/lines/1/sku'],
      );
      expect(issues.within('/body/line'), isEmpty);
      final fields = issues.byField();
      expect(fields.keys, ['/body/sku', '/body/lines/0/quantity', '/body/lines/1/sku']);
      expect([for (final issue in issues.unclaimed(fields.keys)) issue.code], ['cadence.forbidden']);
    });
  });
}
