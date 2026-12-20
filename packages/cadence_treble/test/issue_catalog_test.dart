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

/// A domain kind with no params.
final class Frozen extends DomainIssue {
  const Frozen();

  static const info = IssueInfo<Frozen>('shop.frozen', status: 423, fromParams: fromParams);

  static Checked<Frozen> fromParams(Map<String, Object?> params) => const Pass(Frozen());

  @override
  IssueInfo<Frozen> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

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

/// The params of the issue [data], or no params.
Map<String, Object?> _paramsOf(Map<String, Object?> data) => (data['params'] as Map<String, Object?>?) ?? const {};

void main() {
  final catalog = IssueCatalog.standard();

  for (final kind in _samples) {
    test('${kind.code} comes back with the same type and params after a problem', () {
      final data = Problem.issueToData(Issue(kind), forClient: true);
      final back = catalog.kindOf(data['code']! as String, _paramsOf(data), status: kind.status);
      expect(back.runtimeType, kind.runtimeType);
      expect(back.params, kind.params);
    });

    test('${kind.code} comes back from the code of a namespace', () {
      final data = Problem.issueToData(Issue(kind), forClient: true, namespace: 'acme');
      final code = data['code']! as String;
      expect(code, startsWith('acme.'));
      final back = IssueCatalog.standard(namespace: 'acme').kindOf(code, _paramsOf(data), status: kind.status);
      expect((back.runtimeType, back.code), (kind.runtimeType, kind.code));
    });
  }

  test('a kind with no params comes back from its code', () {
    expect(catalog.kindOf('cadence.authentication_invalid', const {}, status: 401), isA<AuthenticationInvalid>());
  });

  test('the standard catalog knows each public code of cadence', () {
    expect(catalog.codes, containsAll(_samples.map((kind) => kind.code).toSet()));
    expect(
      catalog.codes,
      isNot(contains(ContractViolation.info.code)),
      reason: 'an internal kind never leaves the server',
    );
  });

  group('with a namespace', () {
    final named = IssueCatalog.standard(namespace: 'acme');

    test('the catalog has the namespace', () {
      expect(named.namespace, 'acme');
    });

    test('a code of cadence is unknown', () {
      expect(named.kindOf('cadence.required', const {}, status: 422), isA<UnknownIssue>());
    });

    test('a domain kind keeps its own code', () {
      final shop = named.withDomain([SkuTaken.info]);
      expect(shop.kindOf('shop.sku_taken', const {'sku': 'A-1'}, status: 409), isA<SkuTaken>());
    });
  });

  group('a catalog with a domain', () {
    final shop = catalog.withDomain([SkuTaken.info, Required.info]);

    test('makes a domain kind with its fromParams', () {
      expect(
        shop.kindOf('shop.sku_taken', const {'sku': 'A-1'}, status: 409),
        isA<SkuTaken>().having((k) => k.sku, 'sku', 'A-1'),
      );
    });

    test('gives UnknownIssue for wrong params', () {
      expect(shop.kindOf('shop.sku_taken', const {'sku': 7}, status: 409), isA<UnknownIssue>());
    });

    test('gives UnknownIssue with the code, the params and the status for an unknown code', () {
      expect(
        shop.kindOf('shop.new_code', const {'a': 1}, status: 400),
        UnknownIssue('shop.new_code', const {'a': 1}, status: 400),
      );
    });

    test('keeps the decoder of an info with no fromParams', () {
      expect(shop.kindOf('cadence.required', const {}, status: 422), isA<Required>());
    });
  });

  group('the catalog of an endpoint', () {
    const endpoint = Endpoint<Object?>.get(
      '/products',
      name: 'ListProducts',
      incoming: RequestContract<Object?>(name: 'IncomingListProducts', read: _readNothing),
      authentication: .none,
      responses: {
        400: ResponseSpec.problem(issues: {SkuTaken.info}),
      },
      issues: {Frozen.info},
    );

    test('has the kinds of the endpoint and of its problem responses', () {
      final declared = catalog.forEndpoint(endpoint);
      expect(declared.kindOf('shop.sku_taken', const {'sku': 'A-1'}, status: 400), isA<SkuTaken>());
      expect(declared.kindOf('shop.frozen', const {}, status: 423), isA<Frozen>());
      expect(declared.kindOf('cadence.required', const {}, status: 422), isA<Required>());
    });

    test('keeps the kinds of the client before the kinds of the endpoint', () {
      const own = IssueInfo<Frozen>('shop.sku_taken', status: 409, fromParams: Frozen.fromParams);
      final declared = catalog.withDomain([own]).forEndpoint(endpoint);
      expect(declared.kindOf('shop.sku_taken', const {'sku': 'A-1'}, status: 400), isA<Frozen>());
    });
  });

  test('the standard catalog gives UnknownIssue with the code for a domain code', () {
    expect(catalog.kindOf('shop.sku_taken', const {'sku': 'A-1'}, status: 409).code, 'shop.sku_taken');
  });

  test('the standard catalog gives UnknownIssue for params that the kind does not read', () {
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

    test('find the issues within a pointer', () {
      expect(issues.within('/body/lines').map((issue) => issue.pointer), [
        '/body/lines/0/quantity',
        '/body/lines/1/sku',
      ]);
      expect(issues.within('/body/line'), isEmpty);
    });

    test('group the issues by field, and give the issues of no field', () {
      final fields = issues.byField();
      expect(fields.keys, ['/body/sku', '/body/lines/0/quantity', '/body/lines/1/sku']);
      expect(issues.unclaimed(fields.keys).map((issue) => issue.code), ['cadence.forbidden']);
    });
  });
}
