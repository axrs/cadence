import 'dart:io';

import 'package:test/test.dart';

import '../tool/src/reference_rules.dart';

void main() {
  final rows = issueKindsIn(Directory('.'));
  IssueKindRow row(String code) => rows.singleWhere((row) => row.code == code);

  test('each kind comes from its source, with its status, params and default source', () {
    final notFound = row('cadence.not_found');
    expect((notFound.name, notFound.package, notFound.status), ('NotFound', 'cadence_contract', 404));
    expect(notFound.params, ['resource', 'id?']);
    expect(row('cadence.malformed').source, 'body');
  });

  test('a kind gets its visibility and its source from the class that it extends', () {
    expect(row('cadence.unexpected').internal, isTrue);
    expect(row('cadence.unexpected').source, 'internal');
    expect(row('cadence.required').source, 'body');
    expect(row('cadence.not_found').internal, isFalse);
  });

  test('a field with params gives the params of its class', () {
    expect(row('cadence.too_large').params, ['measure', 'limit', 'inclusive']);
  });

  test('the page of the issue kinds is equal to the code', () {
    expect(referenceProblems(Directory('.')), isEmpty);
  });
}
