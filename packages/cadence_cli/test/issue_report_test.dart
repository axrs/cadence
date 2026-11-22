import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/issue_report.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

String record(String suite, String endpoint, int status, List<String> codes) =>
    jsonEncode({'suite': suite, 'endpoint': endpoint, 'status': status, 'codes': codes});

const result = <String, Object?>{
  'issues': <Object?>[],
  'snapshots': <Object?>[],
  'documented': {
    'CreateProduct': ['shop.sku_taken', 'shop.unknown_supplier', 'cadence.malformed'],
    'GetProduct': ['cadence.not_found'],
  },
  'declared': {
    'CreateProduct': {'shop.sku_taken': 'SkuTaken', 'shop.unknown_supplier': 'UnknownSupplier'},
    'GetProduct': <String, Object?>{},
  },
  'untested': {
    'CreateProduct': {'shop.unknown_supplier': 'The fake supplier store is always up.'},
    'GetProduct': <String, Object?>{},
  },
};

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_issues_');
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    await File('${dir.path}/test/a_test.dart').create(recursive: true);
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<void> coverage(List<String> lines, {String file = 'test_a_test.dart.jsonl'}) async {
    final target = File('${dir.path}/$coverageFolder/$file');
    await target.create(recursive: true);
    await target.writeAsString(lines.map((line) => '$line\n').join());
  }

  Future<int> cli(List<String> arguments, {List<FoundIssue> found = const []}) => runCli(
    ['check', ...arguments],
    directory: dir,
    out: out,
    err: err,
    runner: FakeAppRunner(const Pass(result)),
    lints: (_) async => const Pass([]),
    finder: (_) async => Pass(found),
  );

  group('readCoverage', () {
    test('gives null with no folder or with no records', () async {
      expect(readCoverage(dir), isNull);
      await coverage(['not json']);
      expect(readCoverage(dir), isNull);
    });

    test('merges the records, and ignores the records of a test file that does not exist', () async {
      await coverage([
        record('test/a_test.dart', 'CreateProduct', 409, ['shop.sku_taken']),
        record('test/a_test.dart', 'CreateProduct', 400, ['shop.sku_taken', 'shop.x']),
      ]);
      await coverage([
        record('test/gone_test.dart', 'GetProduct', 404, ['cadence.not_found']),
      ], file: 'test_gone_test.dart.jsonl');
      expect(readCoverage(dir), {
        'CreateProduct': {'shop.sku_taken': 'test/a_test.dart', 'shop.x': 'test/a_test.dart'},
      });
    });
  });

  group('issueReport', () {
    const endpoint = DeclaredIssues(
      declared: {'shop.sku_taken': 'SkuTaken', 'shop.late': 'Late'},
      documented: {'shop.sku_taken', 'shop.late', 'cadence.malformed'},
      untested: {'shop.late': 'no clock', 'shop.old': 'gone'},
    );

    test('gives no line if the declarations agree with the tests', () {
      const agreed = DeclaredIssues(
        declared: {'shop.sku_taken': 'SkuTaken', 'shop.late': 'Late'},
        documented: {'shop.sku_taken', 'shop.late'},
        untested: {'shop.late': 'no clock'},
      );
      expect(
        issueReport(
          {'E': agreed},
          {
            'E': {'shop.sku_taken': 'test/a_test.dart'},
          },
          const [],
        ),
        isEmpty,
      );
    });

    test('gives a line for each kind of finding', () {
      final lines = issueReport(
        {'E': endpoint},
        {
          'E': {'shop.late': 'test/a_test.dart', 'shop.sku_taken_2': 'test/a_test.dart'},
        },
        const [FoundIssue(endpoint: 'E', kind: 'Unknown', code: 'shop.unknown', path: 'lib/e.dart', line: 3)],
      );
      expect(lines, [
        'E declares SkuTaken.info (shop.sku_taken), but no test gives it. Add a test, or add it to E.untested with '
            'the reason, or remove it from E.issues',
        'add the kind of shop.sku_taken_2 to E.issues (shop.sku_taken_2, given by test/a_test.dart)',
        'add Unknown.info to E.issues (shop.unknown, made at lib/e.dart:3)',
        'remove Late.info from E.untested (shop.late, given by test/a_test.dart)',
        'E.untested names shop.old, but E.issues does not declare it. Remove it from E.untested',
      ]);
    });
  });

  group('cadence check --issues', () {
    test('with no coverage, says to run dart test, and fails only with --fail', () async {
      expect(await cli(['--issues']), exitOk);
      expect(out.toString(), contains('Run dart test first.'));
      expect(await cli(['--issues', '--fail']), exitProblem);
      expect(out.toString(), contains('1 issue finding(s).'));
    });

    test('agrees with the tests', () async {
      await coverage([
        record('test/a_test.dart', 'CreateProduct', 409, ['shop.sku_taken']),
      ]);
      expect(await cli(['--issues', '--fail']), exitOk);
      expect(out.toString(), contains('--issues: the issues of each endpoint agree with the tests and the handlers.'));
    });

    test('names the endpoint of a declared kind that no test gives', () async {
      await coverage([
        record('test/a_test.dart', 'GetProduct', 404, ['cadence.not_found']),
      ]);
      expect(await cli(['--issues']), exitOk);
      expect(await cli(['--issues', '--fail']), exitProblem);
      expect(
        out.toString(),
        contains('  - CreateProduct declares SkuTaken.info (shop.sku_taken), but no test gives it.'),
      );
    });

    test('writes the line to add for a kind of the analysis, with the relative path', () async {
      await coverage([
        record('test/a_test.dart', 'CreateProduct', 409, ['shop.sku_taken']),
      ]);
      final found = [
        FoundIssue(endpoint: 'GetProduct', kind: 'Gone', code: 'cadence.gone', path: '${dir.path}/lib/g.dart', line: 9),
      ];
      expect(await cli(['--issues', '--fail'], found: found), exitProblem);
      expect(out.toString(), contains('  - add Gone.info to GetProduct.issues (cadence.gone, made at lib'));
      expect(out.toString(), contains('g.dart:9)'));
    });
  });
}
