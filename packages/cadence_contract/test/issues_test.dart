import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

List<String?> pointers(Iterable<Issue> issues) => [for (final issue in issues) issue.pointer];

void main() {
  final name = Issue(const TooSmall(Bound(measure: .length, limit: 1)), at: IssuePath.body / 'name');
  final typo = Issue(const UnknownField('nmae'), at: IssuePath.body / 'nmae', hint: const DidYouMean('name'));
  final id = Issue(const InvalidFormat(Format.pattern('product id')), at: IssuePath.path / 'productId');
  final old = Issue(const UnknownField('legacy'), at: IssuePath.query / 'legacy', severity: .deprecation);
  final all = Issues.of(name, rest: [typo, id, old]);

  group('making', () {
    test('of keeps the first issue and the other issues in order', () {
      expect(all, [name, typo, id, old]);
      expect(all.length, 4);
      expect(all.first, same(name));
    });

    test('single makes one issue with the arguments of Issue', () {
      final issues = Issues.single(const Required(), at: IssuePath.body / 'sku', hint: const Expected('A-1'));
      expect(issues.single.code, 'cadence.required');
      expect(issues.single.pointer, '/body/sku');
      expect(issues.single.hint, isA<Expected>());
    });

    test('single takes an explicit source', () {
      expect(Issues.single(const Conflict(), source: .store).single.source, IssueSource.store);
    });
  });

  test('+ keeps the order and does not change either collection', () {
    final left = Issues.of(name);
    final right = Issues.of(typo, rest: [id]);
    expect(left + right, [name, typo, id]);
    expect(left, [name]);
    expect(right, [typo, id]);
  });

  group('under, prefixed and rehome', () {
    final nested = Issues.of(
      Issue(const Required(), at: IssuePath.root / 'postcode'),
      rest: [Issue(const UnknownField('x'), at: IssuePath.root / 'x')],
    );

    test('under puts every issue under the source', () {
      expect(pointers(nested.under(.query)), ['/query/postcode', '/query/x']);
    });

    test('prefixed adds the segment to every path', () {
      expect(pointers(nested.prefixed(const FieldKey('address')).prefixed(const ItemIndex(0))), [
        '/body/0/address/postcode',
        '/body/0/address/x',
      ]);
    });

    test('rehome puts an issue without a pointer at a field', () {
      final taken = Issues.single(const Conflict(reason: 'sku_taken'));
      expect(taken.single.pointer, isNull);
      final placed = taken.rehome(IssuePath.body / 'sku');
      expect(placed.single.pointer, '/body/sku');
      expect(placed.single.source, IssueSource.body);
    });

    test('rehome with a relative path keeps the source', () {
      final placed = Issues.of(name).rehome(IssuePath.root / 'title');
      expect(placed.single.source, IssueSource.body);
      expect(placed.single.pointer, '/body/title');
    });

    test('the operations keep the kind and the other fields', () {
      final placed = Issues.of(typo).prefixed(const FieldKey('product')).single;
      expect(placed.kind, same(typo.kind));
      expect(placed.hint, same(typo.hint));
    });
  });

  group('queries', () {
    test('errors and deprecations filter by severity', () {
      expect(all.errors, [name, typo, id]);
      expect(all.deprecations, [old]);
    });

    test('bySource groups the issues in order', () {
      final groups = all.bySource;
      expect(groups.keys, [IssueSource.body, IssueSource.path, IssueSource.query]);
      expect(groups[IssueSource.body], [name, typo]);
      expect(() => groups[IssueSource.body]!.add(id), throwsUnsupportedError);
      expect(() => groups.remove(IssueSource.path), throwsUnsupportedError);
    });

    test('at finds the issues with a pointer', () {
      expect(all.at('/body/nmae'), [typo]);
      expect(all.at('/path/productId'), [id]);
      expect(all.at('/body/missing'), isEmpty);
    });
  });

  test('toString shows the line of each issue', () {
    expect(Issues.of(name, rest: [typo]).toString(), 'Issues(${name.describe()}; ${typo.describe()})');
  });

  test('describe gives one line for each issue, with the prefix and the namespace', () {
    final issues = Issues.of(name, rest: [typo]);
    expect(issues.describe(), '- ${name.describe()}\n- ${typo.describe()}');
    expect(issues.describe(prefix: '  '), '  ${name.describe()}\n  ${typo.describe()}');
    expect(issues.describe(namespace: 'shop').split('\n').first, startsWith('- shop.too_small'));
  });
}
