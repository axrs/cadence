import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  const selection = FieldSelection.allow({'name', 'price.amount', 'price.currency'});

  group('FieldSelection.select', () {
    test('gives the selected paths in the sequence of the query, with no spaces and no repeats', () {
      expect(
        selection.select(' price.amount, name,,price.amount').valueOrNull,
        const ChosenFields(included: ['price.amount', 'name']),
      );
    });

    test('a missing or empty query gives no path, so the response is whole', () {
      expect(selection.select(null).valueOrNull?.isWhole, isTrue);
      expect(selection.select('').valueOrNull?.isWhole, isTrue);
      expect(selection.select(' , ').valueOrNull, ChosenFields.whole);
    });

    test('a - before a path excludes it, and the query can mix included and excluded paths', () {
      expect(
        selection.select('-price.amount, name, - price.currency,-price.amount').valueOrNull,
        const ChosenFields(included: ['name'], excluded: ['price.amount', 'price.currency']),
      );
      expect(selection.select('name,-name').valueOrNull, const ChosenFields(included: ['name'], excluded: ['name']));
    });

    test('an excluded path that the endpoint does not allow, and a - with no path, are issues', () {
      final issues = selection.select('-cost,-,name').issuesOrNull;
      expect([for (final issue in issues ?? const <Issue>[]) issue.kind.params['path']], ['-cost', '-']);
    });

    test('each path that the endpoint does not allow is an issue at /query/fields, with status 400', () {
      final issues = selection.select('name,cost,price').issuesOrNull!;
      expect(
        [for (final issue in issues) (issue.code, issue.at.pointer, issue.kind.params['path'])],
        [
          ('cadence.field_not_selectable', '/query/fields', 'cost'),
          ('cadence.field_not_selectable', '/query/fields', 'price'),
        ],
      );
      expect([
        for (final issue in issues) issue.kind.params['allowed'],
      ], everyElement(['name', 'price.amount', 'price.currency']));
      expect({for (final issue in issues) issue.source}, {IssueSource.query});
      expect(issues.status, 400);
    });

    test('a repeated unknown path gives one issue, and more than maxIssues issues stop with TooManyIssues', () {
      expect(selection.select('cost,cost, cost,-cost').issuesOrNull, hasLength(2));
      final query = [for (var i = 0; i < 4000; i++) 'x$i'].join(',');
      final issues = selection.select(query, maxIssues: 5).issuesOrNull!;
      expect(
        [for (final issue in issues) issue.code],
        [
          ...List.filled(5, 'cadence.field_not_selectable'),
          'cadence.too_many_issues',
        ],
      );
      expect(selection.select(query).issuesOrNull, hasLength(101), reason: 'the default maximum is 100');
    });

    test('a repeated path is kept one time in each list, at its first place', () {
      final query = [for (var i = 0; i < 1000; i++) 'name,-price.amount,price.currency'].join(',');
      expect(
        selection.select(query).valueOrNull,
        const ChosenFields(included: ['name', 'price.currency'], excluded: ['price.amount']),
      );
    });

    test('FieldSelection.none allows no path', () {
      expect(FieldSelection.none.isAllowed, isFalse);
      expect(FieldSelection.none.select('name').issuesOrNull, hasLength(1));
      expect(FieldSelection.none.toString(), 'FieldSelection.none');
      expect(selection.toString(), 'FieldSelection.allow(name, price.amount, price.currency)');
    });
  });

  test('an endpoint has FieldSelection.none by default, and keeps the selection that it gets', () {
    const contract = RequestContract(name: 'IncomingNothing', read: _nothing);
    const plain = Endpoint.get(
      '/products',
      name: 'ListProducts',
      incoming: contract,
      authentication: .none,
      responses: {204: ResponseSpec.empty()},
    );
    const sparse = Endpoint.get(
      '/products',
      name: 'ListProducts',
      incoming: contract,
      authentication: .none,
      responses: {204: ResponseSpec.empty()},
      fields: selection,
    );
    expect(plain.fields, same(FieldSelection.none));
    expect(sparse.fields.paths, {'name', 'price.amount', 'price.currency'});
  });

  test('the English message names the path and the paths that a client can select', () {
    final issue = Issue(const FieldNotSelectable('cost', ['name', 'price.amount']));
    expect(
      const EnglishIssueMessages().message(issue),
      'The field cost cannot be selected. Select some of: name, price.amount',
    );
  });
}

Checked<int> _nothing(RequestReader r) => r.build(() => 0);
