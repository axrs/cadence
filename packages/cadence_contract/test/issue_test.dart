import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/test_issue.dart';

final class SkuTaken extends DomainIssue {
  const SkuTaken(this.sku);

  static const info = IssueInfo<SkuTaken>('shop.sku_taken', status: 409, fromParams: SkuTaken.fromParams);

  static Checked<SkuTaken> fromParams(Map<String, Object?> params) => switch (params['sku']) {
    final String sku => Pass(SkuTaken(sku)),
    _ => Fail(Issues.of(issue('test.bad_params'))),
  };

  final String sku;

  @override
  IssueInfo<SkuTaken> get descriptor => SkuTaken.info;

  @override
  Map<String, Object?> get params => {'sku': sku};
}

void main() {
  group('source', () {
    test('comes from a source root in the path', () {
      expect(Issue(const SkuTaken('A'), at: IssuePath.body / 'sku').source, IssueSource.body);
    });

    test('comes from the kind when the path is relative', () {
      expect(Issue(const SkuTaken('A')).source, IssueSource.resource);
      expect(Issue(const TestIssue('x', defaultSource: .query)).source, IssueSource.query);
    });

    test('an explicit source applies before the path and the kind', () {
      expect(Issue(const SkuTaken('A'), source: .store, at: .body).source, IssueSource.store);
    });
  });

  group('pointer', () {
    test('comes from a path with a source root', () {
      expect(Issue(const SkuTaken('A'), at: IssuePath.body / 'sku').pointer, '/body/sku');
    });

    test('puts a relative path under a source of the request', () {
      final issue = Issue(const TestIssue('x', defaultSource: .body), at: IssuePath.root / 'lines' / 2);
      expect(issue.pointer, '/body/lines/2');
    });

    test('is the source root when the path is empty and the source is a part of the request', () {
      expect(Issue(const TestIssue('x', defaultSource: .query)).pointer, '/query');
    });

    test('is null when the source is not a part of the request and the path is empty', () {
      expect(Issue(const SkuTaken('A')).pointer, isNull);
      expect(Issue(Unexpected(StateError('x'))).pointer, isNull);
    });
  });

  group('the kind', () {
    final issue = Issue(const SkuTaken('A-1'));

    test('gives the code, the status, the visibility and the params', () {
      expect(issue.code, 'shop.sku_taken');
      expect(issue.status, 409);
      expect(issue.visibility, Visibility.public);
      expect(issue.params, {'sku': 'A-1'});
    });

    test('a client makes the kind again from its params with fromParams', () {
      final made = SkuTaken.info.fromParams!(issue.params);
      expect((made.valueOrNull!).sku, 'A-1');
    });

    test('Unexpected is internal, has status 500 and has no params', () {
      final unexpected = Issue(Unexpected(StateError('secret'), .current));
      expect(unexpected.code, 'cadence.unexpected');
      expect(unexpected.status, 500);
      expect(unexpected.visibility, Visibility.internal);
      expect(unexpected.source, IssueSource.internal);
      expect(unexpected.params, isEmpty);
      expect(Unexpected.info.fromParams, isNull);
    });

    test('a switch on a kind can tell the kinds of an app from the kinds of the framework', () {
      String group(IssueKind kind) => switch (kind) {
        DomainIssue() => 'app',
        // An issue has many kinds, and an app adds its own. The other kinds share one answer.
        // ignore: avoid-wildcard-cases-with-sealed-classes
        _ => 'framework',
      };
      expect(group(const SkuTaken('A')), 'app');
      expect(group(const Unexpected(1)), 'framework');
      expect(group(const Required()), 'framework');
    });
  });

  group('defaults', () {
    test('an issue is an error with no record of the value, no hint and no causes', () {
      final issue = Issue(const SkuTaken('A'));
      expect(issue.severity, Severity.error);
      expect(issue.received, isA<Unrecorded>());
      expect(issue.hint, isNull);
      expect(issue.causes, isNull);
      expect(issue.at, IssuePath.root);
    });

    test('keeps the received value, the hint and the causes that it gets', () {
      final causes = Issues.of(issue('a'));
      final full = Issue(
        const SkuTaken('A'),
        severity: .warning,
        received: const Redacted(length: 12),
        hint: const DidYouMean('sku'),
        causes: causes,
      );
      expect(full.severity, Severity.warning);
      expect((full.received as Redacted).length, 12);
      expect((full.hint! as DidYouMean).candidate, 'sku');
      expect(full.causes, same(causes));
    });
  });

  group('under', () {
    test('puts a relative path under the source', () {
      final nested = Issue(const TestIssue('x'), at: IssuePath.root / 'postcode').under(.body);
      expect(nested.source, IssueSource.body);
      expect(nested.at, IssuePath.body / 'postcode');
      expect(nested.pointer, '/body/postcode');
    });

    test('moves a path from a different source root', () {
      expect((Issue(const TestIssue('x'), at: IssuePath.query / 'a').under(.body)).pointer, '/body/a');
    });
  });

  group('prefixed', () {
    test('adds a key or an index at the start of the path and keeps the source', () {
      final issue = Issue(const TestIssue('x'), at: IssuePath.body / 'quantity');
      final placed = issue.prefixed(const ItemIndex(1)).prefixed(const FieldKey('lines'));
      expect(placed.pointer, '/body/lines/1/quantity');
      expect(placed.source, IssueSource.body);
    });

    test('keeps a relative path relative', () {
      final issue = Issue(const TestIssue('x'), at: IssuePath.root / 'postcode').prefixed(const FieldKey('address'));
      expect(issue.at, IssuePath.root / 'address' / 'postcode');
    });

    test('keeps the other fields', () {
      final issue = Issue(const SkuTaken('A'), received: const Recorded('A'), hint: const Because('unique'));
      final placed = issue.prefixed(const FieldKey('sku'));
      expect(placed.kind, same(issue.kind));
      expect((placed.received as Recorded).value, 'A');
      expect((placed.hint! as Because).reason, 'unique');
    });
  });

  test('toString shows the code and the pointer', () {
    expect(Issue(const SkuTaken('A'), at: IssuePath.body / 'sku').toString(), 'Issue(shop.sku_taken at /body/sku)');
    expect(Issue(const SkuTaken('A')).toString(), 'Issue(shop.sku_taken)');
  });

  test('describe gives the code, the pointer if it is not empty, the hint, and a label for a warning', () {
    expect(
      Issue(const Required(), at: IssuePath.body / 'title', hint: const Because('a note needs a title')).describe(),
      'cadence.required at /body/title: a note needs a title',
    );
    expect(Issue(const Required()).describe(), 'cadence.required', reason: 'an empty path gives no " at "');
    expect(Issue(const SkuTaken('A')).describe(), 'shop.sku_taken', reason: 'no pointer, so no " at "');
    expect(Issue(const SkuTaken('A'), severity: .warning).describe(), 'warning: shop.sku_taken');
    expect(Issue(const Required()).describe(namespace: 'my_notes'), 'my_notes.required');
    expect(
      Issue(const Required(), hint: const DidYouMean('title')).describe(),
      'cadence.required: did you mean title?',
    );
    expect(
      Issue(const Required(), hint: const Because('why')).toString(),
      'Issue(cadence.required at /body: why)',
      reason: 'toString keeps the reason',
    );
  });
}
