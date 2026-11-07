import 'package:test/test.dart';

import '../tool/src/dcm_issue.dart';

const kReport =
    '\x1B[33mWARNING\x1B[0m   Calling this method/property may throw an exception.\n'
    r'    at packages\cadence\lib\a.dart:12:5'
    '\n'
    '    avoid-unsafe-collection-methods : https://dcm.dev/docs/rules/common/avoid-unsafe-collection-methods\n'
    '\n'
    'STYLE     Avoid explicit field names.\r\n'
    '    at packages/cadence/lib/a.dart:20:3\r\n'
    '    avoid-explicit-pattern-field-name : https://dcm.dev/docs/rules/dart/avoid-explicit-pattern-field-name\r\n'
    'STYLE     Avoid explicit field names.\n'
    '    at tool/b.dart:4:3\n'
    '    avoid-explicit-pattern-field-name : https://dcm.dev/docs/rules/dart/avoid-explicit-pattern-field-name\n'
    'Scanning 3 files...\n';

void main() {
  final issues = parseDcmReport(kReport);

  test('parseDcmReport reads each issue, with no colors and with / in the paths', () {
    expect(
      [for (final issue in issues) '${issue.file}:${issue.line} ${issue.rule}'],
      [
        'packages/cadence/lib/a.dart:12 avoid-unsafe-collection-methods',
        'packages/cadence/lib/a.dart:20 avoid-explicit-pattern-field-name',
        'tool/b.dart:4 avoid-explicit-pattern-field-name',
      ],
    );
    expect(issues.first.message, 'Calling this method/property may throw an exception.');
  });

  test('countDcmIssues gives the files and the rules in order', () {
    expect(countDcmIssues(issues), {
      'packages/cadence/lib/a.dart': {'avoid-explicit-pattern-field-name': 1, 'avoid-unsafe-collection-methods': 1},
      'tool/b.dart': {'avoid-explicit-pattern-field-name': 1},
    });
  });

  test('compareDcm gives the added issues and the fixed counts', () {
    final (:added, :fixed) = compareDcm(countDcmIssues(issues), {
      'packages/cadence/lib/a.dart': {'avoid-explicit-pattern-field-name': 1, 'avoid-unsafe-collection-methods': 2},
    }, issues);
    expect(added, [
      'tool/b.dart: avoid-explicit-pattern-field-name has 1 issues, and the baseline has 0.',
      '  tool/b.dart:4: Avoid explicit field names. (avoid-explicit-pattern-field-name)',
    ]);
    expect(fixed, [
      'packages/cadence/lib/a.dart: avoid-unsafe-collection-methods has 1 issues, and the baseline has 2.',
    ]);
  });

  test('dcmMissing finds the error of a shell with no dcm command', () {
    expect(
      dcmMissing("'dcm' is not recognized as an internal or external command,\r\noperable program or batch file."),
      isTrue,
    );
    expect(dcmMissing('sh: dcm: command not found'), isTrue);
    expect(dcmMissing('/bin/sh: 1: dcm: not found'), isTrue);
    expect(dcmMissing(kReport), isFalse);
  });

  test('dcmFailed finds a report of a stopped analysis', () {
    expect(dcmFailed('Oops! Something went wrong'), isTrue);
    expect(dcmFailed(kReport), isFalse);
  });
}
