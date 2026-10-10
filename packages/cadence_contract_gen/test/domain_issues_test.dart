import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_contract_gen/builder.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:test/test.dart';

import 'fixtures/domain_issues.dart';
import 'support/resolve.dart';

void main() {
  test('the part file is the same as the output of the generator', () async {
    final generated = generateContracts(
      await resolveLibrary('test/fixtures/domain_issues.dart'),
      partOf: 'domain_issues.dart',
    );
    expect(generated.errors, isEmpty);
    expect(
      generated.source,
      File('test/fixtures/domain_issues.g.dart').readAsStringSync().replaceAll('\r\n', '\n'),
      reason: 'Run `dart run build_runner build` in cadence_contract_gen.',
    );
  });

  test('the generator reports each problem of each issue kind, and writes no source', () async {
    final generated = generateContracts(
      await resolveLibrary('test/invalid/invalid_issues.dart'),
      partOf: 'invalid_issues.dart',
    );
    expect(generated.source, isNull);
    expect(generated.errors, [
      'Plain: a class with `@IssueCode` must extend `DomainIssue`.',
      'Reserved: the code "cadence.mine" is empty or has the prefix `cadence.` of the framework.',
      'Reserved: the status 200 of an issue kind must be from 400 to 599.',
    ]);
  });

  test('the kind gives its code, its status and its params from the generated info', () {
    const kind = StockTooLow(available: 2, skus: ['A', 'B']);
    expect((kind.code, kind.status, kind.descriptor), ('shop.stock_too_low', 422, StockTooLow.info));
    expect(kind.params, {
      'available': 2,
      'skus': ['A', 'B'],
    });
    expect(const StockTooLow(available: 0, skus: [], warehouse: 'w1').params['warehouse'], 'w1');
    expect(const CatalogFrozen().params, isEmpty);
    expect(const SkuTaken('A').params, {'sku': 'A'});
  });

  group('the catalog of a client', () {
    final catalog = IssueCatalog.standard().withDomain([SkuTaken.info, StockTooLow.info, CatalogFrozen.info]);

    test('makes each kind again from the params of its problem', () {
      for (final kind in const <DomainIssue>[
        SkuTaken('ABC-1'),
        StockTooLow(available: 1, skus: ['ABC-1'], warehouse: 'north'),
        StockTooLow(available: 0, skus: []),
        CatalogFrozen(),
      ]) {
        final again = catalog.kindOf(kind.code, {...kind.params, 'added_later': true}, status: kind.status);
        expect(again.runtimeType, kind.runtimeType, reason: kind.code);
        expect(again.params, kind.params, reason: kind.code);
      }
    });

    test('gives UnknownIssue for params that are missing or not correct', () {
      expect(catalog.kindOf('shop.sku_taken', const {}, status: 409), isA<UnknownIssue>());
      expect(
        catalog.kindOf('shop.stock_too_low', const {'available': 'two', 'skus': []}, status: 422),
        isA<UnknownIssue>(),
      );
      expect(SkuTaken.info.fromParams!(const {'sku': 1}), isA<Fail<SkuTaken>>());
    });
  });
}
