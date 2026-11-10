import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'expect_pagination_test.dart' show ListHandler, Product, cursor, keyset, listProducts, products;

/// The limit allows the 56 requests of `expectPagination`, and no more. The checks before it send more requests to
/// the store, so the paging passes only after a reset of the counts.
const _perIp = RateLimit.perIp(56, per: Duration(minutes: 1), name: 'per-ip');

/// An app with one route with paging, and no authentication.
MkApp<String> _app(
  List<Product> store, {
  List<RateLimit> limits = const [],
  SecurityPolicy? security,
  String namespace = Problem.defaultNamespace,
}) => MkApp<String>(
  routes: [Route.of(listProducts(cursor), (_) => ListHandler(store, keyset))],
  dependencies: 'deps',
  namespace: namespace,
  rateLimits: MkRateLimits(defaults: limits),
  security: security ?? const SecurityPolicy.strict(),
);

PageSeed _seed(List<Product> store) => PageSeed(
  seed: (count) => store
    ..clear()
    ..addAll(products(count)),
);

void main() {
  test('the report lists each check that ran, and each check that it skipped with the reason', () async {
    final store = <Product>[];
    final report = await expectConventions(
      _app(store),
      seeds: const ConventionSeeds(snapshots: null),
    );
    expect(report.ran, ['expectSecureDefaults', 'expectRedacted']);
    expect(report.skipped, [
      'expectContractSnapshots: ConventionSeeds.snapshots is null',
      'the rate-limit headers: no route has rate limits',
      startsWith('expectPagination(ListProducts): no seed. Give ConventionSeeds(pages: {ListProducts: PageSeed'),
    ]);
    expect('$report', contains('and skipped 3:'));
  });

  test('with a seed, the paging runs, and the counts of the limits do not go from one check to the next', () async {
    final store = <Product>[];
    final report = await expectConventions(
      _app(store, limits: const [_perIp]),
      seeds: ConventionSeeds(snapshots: null, pages: {'ListProducts': _seed(store)}),
    );
    expect(report.ran, [
      'expectSecureDefaults',
      'expectRedacted',
      'the rate-limit headers',
      'expectPagination(ListProducts)',
    ]);
    expect(report.skipped, ['expectContractSnapshots: ConventionSeeds.snapshots is null']);
  });

  test('the snapshots use the namespace of the app, as expectAppSnapshots and cadence check do', () async {
    final dir = await Directory.systemTemp.createTemp('cadence_conventions_');
    addTearDown(() => dir.delete(recursive: true));
    final app = _app(<Product>[], namespace: 'shop');
    // The first call writes the snapshot, and fails so that a person examines it.
    expect(() => expectAppSnapshots(app.app, dir: dir.path), throwsA(isA<TestFailure>()));
    expectAppSnapshots(app.app, dir: dir.path);
    final report = await expectConventions(app, seeds: ConventionSeeds(snapshots: dir.path));
    expect(report.ran, contains('expectContractSnapshots'));
  });

  test('a check that fails, fails the test', () async {
    final app = _app(
      <Product>[],
      security: const SecurityPolicy.relaxed(
        environment: .local,
        cors: Cors.allow(origins: {'*'}),
      ),
    );
    await expectLater(
      expectConventions(app, seeds: const ConventionSeeds(snapshots: null)),
      throwsA(isA<TestFailure>().having((failure) => failure.message, 'message', contains('expectSecureDefaults'))),
    );
  });
}
