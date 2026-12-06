import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

RawRequest request(String target, {Map<String, Object> headers = const {}}) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(target),
  headers: Headers.of(headers),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

void main() {
  group('VersionSource.path', () {
    const path = VersionSource.path();

    test('reads the first segment and gives the path that remains', () {
      expect(path.read(request('/v2/products/prd_1')), '2');
      expect((path as PathVersion).split('/v2/products/prd_1'), (version: '2', rest: '/products/prd_1'));
      expect(path.split('/v2026-12-01'), (version: '2026-12-01', rest: '/'));
    });

    for (final target in ['/products/prd_1', '/v', '/', '/version2/x', '/videos/1', '/products/v2']) {
      test('gives null for $target, because the first segment does not have the form of the pattern', () {
        expect(path.read(request(target)), isNull);
      });
    }

    test('uses a different pattern', () {
      const api = PathVersion(pattern: '/api-{version}');
      expect(api.split('/api-3/products'), (version: '3', rest: '/products'));
      expect(api.split('/v3/products'), isNull);
      expect(api.label, 'path /api-{version}');
    });
  });

  test('VersionSource.header reads the header with any case of its name', () {
    const header = VersionSource.header('api-version');
    expect(header.read(request('/products', headers: {'Api-Version': ' 2 '})), '2');
    expect(header.read(request('/products')), isNull);
    expect(header, const VersionSource.header('API-Version'));
  });

  test('VersionSource.mediaTypeParam reads the parameter of the first media range that has it', () {
    const param = VersionSource.mediaTypeParam();
    expect(param.read(request('/products', headers: {'accept': 'text/html, application/json; v=2'})), '2');
    expect(param.read(request('/products', headers: {'accept': 'application/json'})), isNull);
    expect(param.read(request('/products')), isNull);
    expect(
      const VersionSource.mediaTypeParam(param: 'version').read(
        request('/products', headers: {'accept': 'application/json; version="3"'}),
      ),
      '3',
    );
  });

  test('VersionSource.vendorMediaType reads the version from the subtype', () {
    const vendor = VersionSource.vendorMediaType(vendor: 'shop');
    expect(vendor.read(request('/products', headers: {'accept': 'application/vnd.shop.v2+json'})), '2');
    expect(vendor.read(request('/products', headers: {'accept': 'application/vnd.shop.v3'})), '3');
    expect(vendor.read(request('/products', headers: {'accept': 'application/vnd.other.v2+json'})), isNull);
    expect(vendor.read(request('/products', headers: {'accept': 'application/vnd.shop.v+json'})), isNull);
  });

  test('VersionSource.query reads the query parameter', () {
    const query = VersionSource.query('api-version');
    expect(query.read(request('/products?api-version=2026-12-01')), '2026-12-01');
    expect(query.read(request('/products')), isNull);
  });

  test('each source has a label for a person', () {
    expect(
      [
        const VersionSource.path(),
        const VersionSource.header('api-version'),
        const VersionSource.mediaTypeParam(),
        const VersionSource.vendorMediaType(vendor: 'shop'),
        const VersionSource.query('v'),
      ].map((source) => '$source'),
      [
        'path /v{version}',
        'header api-version',
        'media type parameter v',
        'vendor media type vnd.shop',
        'query v',
      ],
    );
  });

  group('VersionPolicy', () {
    test('single has the version 1, no source and no echo header', () {
      const policy = VersionPolicy.single();
      expect(policy.isSingle, isTrue);
      expect(policy.known, [const ApiVersion.major(1)]);
      expect(policy.sources, isEmpty);
      expect(policy.echoHeader, isNull);
      expect((policy.whenMissing as UseVersion).version, const ApiVersion.major(1));
    });

    group('with two versions', () {
      final policy = VersionPolicy(
        scheme: .major,
        versions: [
          VersionInfo(const ApiVersion.major(2), released: DateTime.utc(2026, 12)),
          VersionInfo(
            const ApiVersion.major(1),
            released: DateTime.utc(2026),
            deprecated: DateTime.utc(2026, 12),
            sunset: DateTime.utc(2027, 6),
            migrationGuide: Uri.parse('https://example.com/v2'),
          ),
        ],
      );

      test('has the path and the header api-version as the default sources', () {
        expect(policy.isSingle, isFalse);
        expect(policy.sources, [const VersionSource.path(), const VersionSource.header('api-version')]);
        expect(policy.echoHeader, 'api-version');
      });

      test('knows the versions, in sequence', () {
        expect(policy.known, [const ApiVersion.major(1), const ApiVersion.major(2)]);
      });

      test('gives the information of a known version, and null for another version', () {
        expect(policy.infoOf(const ApiVersion.major(1))?.sunset, DateTime.utc(2027, 6));
        expect(policy.infoOf(const ApiVersion.major(3)), isNull);
      });
    });
  });

  test('unversionedPath removes a path version, as the engine does before it routes', () {
    final policy = VersionPolicy(
      scheme: .major,
      versions: [VersionInfo(const ApiVersion.major(1), released: DateTime.utc(2026))],
    );
    expect(policy.unversionedPath('/v1/_admin/info'), '/_admin/info');
    expect(policy.unversionedPath('/_admin/info'), '/_admin/info');
    expect(policy.unversionedPath('/videos/1'), '/videos/1');
    expect(const VersionPolicy.single().unversionedPath('/v1/_admin/info'), '/v1/_admin/info');
  });

  test('VersionInfo is retired at the sunset and after it', () {
    final info = VersionInfo(const ApiVersion.major(1), released: DateTime.utc(2026), sunset: DateTime.utc(2027));
    expect(info.retiredAt(DateTime.utc(2026, 12, 31)), isFalse);
    expect(info.retiredAt(DateTime.utc(2027)), isTrue);
    expect(VersionInfo(const ApiVersion.major(2), released: DateTime.utc(2026)).retiredAt(DateTime.utc(2099)), isFalse);
  });

  test('MissingVersion.resolve keeps the function', () {
    final missing = MissingVersion.resolve(
      (request) => request.principal?.claims['api_version'] == 2 ? const ApiVersion.major(2) : null,
    );
    expect((missing as ResolveVersion).resolve(request('/products')), isNull);
    expect(const MissingVersion.required(), isA<RequireVersion>());
    expect(const MissingVersion.latest(), isA<LatestVersion>());
  });
}
