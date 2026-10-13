import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart' hide Gone;
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'strict_mode_test.dart' show Gone, failure, route;

MkApp<Object?> mkApp(IssueCoverage coverage, {bool strict = true}) => MkApp<Object?>(
  routes: [route()],
  dependencies: null,
  work: const UnitOfWork.none(reason: 'a test of the issue coverage'),
  strict: strict,
  coverage: coverage,
);

void main() {
  group('IssueCoverage', () {
    test('records the domain issues of each response', () async {
      final coverage = IssueCoverage.memory();
      final app = mkApp(coverage);
      await app.send(MkRequest.get('/items/gone'));
      await app.send(MkRequest.get('/items/ok'));
      expect(coverage.records, [
        CoverageRecord(
          suite: 'test/issue_coverage_test.dart',
          endpoint: 'GetItem',
          status: 410,
          codes: [Gone.info.code],
        ),
      ]);
    });

    test('records an issue that the endpoint does not declare', () async {
      final coverage = IssueCoverage.memory();
      final app = mkApp(coverage);
      expect(await failure(() => app.send(MkRequest.get('/items/missing'))), contains('is not documented'));
      expect(coverage.records.single.codes, [NotFound.info.code]);
    });

    test('does not record the implied issues or the internal issues', () async {
      final coverage = IssueCoverage.memory();
      final app = mkApp(coverage, strict: false);
      await app.send(MkRequest.get('/items/throws'));
      expect(coverage.records, isEmpty);
      final strict = mkApp(coverage);
      await strict.send(MkRequest.get('/items/ok').accept('text/x-none'));
      expect(coverage.records, isEmpty);
    });

    test('keeps one record for the same response', () async {
      final coverage = IssueCoverage.memory();
      final app = mkApp(coverage);
      await app.send(MkRequest.get('/items/gone'));
      await app.send(MkRequest.get('/items/gone'));
      expect(coverage.records, hasLength(1));
    });

    test('records nothing with strict mode off', () async {
      final app = mkApp(IssueCoverage.memory(), strict: false);
      expect(app.coverage, isNull);
    });

    test('the strict MkApp uses the shared coverage by default', () {
      final app = MkApp<Object?>(
        routes: [route()],
        dependencies: null,
        work: const UnitOfWork.none(reason: 'a test of the issue coverage'),
      );
      expect(app.coverage, same(IssueCoverage.shared));
    });

    test('writes one file for each test file, and empties it at the first request', () async {
      final folder = Directory.systemTemp.createTempSync('issue_coverage_');
      addTearDown(() => folder.deleteSync(recursive: true));
      final first = IssueCoverage.files(folder);
      await mkApp(first).send(MkRequest.get('/items/gone'));
      final files = folder.listSync().whereType<File>().toList();
      expect(files.single.path, endsWith('test_issue_coverage_test.dart.jsonl'));
      expect(IssueCoverage.read(folder), first.records);

      // A new run of the same test file replaces the records of the last run.
      final second = IssueCoverage.files(folder);
      await mkApp(second).send(MkRequest.get('/items/ok'));
      expect(IssueCoverage.read(folder), isEmpty);
    });

    test('read gives an empty list for a folder that does not exist', () {
      expect(IssueCoverage.read(Directory('${Directory.systemTemp.path}/no_such_coverage_folder')), isEmpty);
    });
  });

  group('CoverageRecord', () {
    test('a line gives the same record', () {
      final record = CoverageRecord(suite: 's', endpoint: 'E', status: 409, codes: ['b', 'a']);
      expect(record.codes, ['a', 'b']);
      expect(CoverageRecord.parse(record.toLine()), record);
    });

    test('parse gives null for a line that is not a record', () {
      expect(CoverageRecord.parse('not json'), isNull);
      expect(CoverageRecord.parse('{"suite": "s"}'), isNull);
      expect(CoverageRecord.parse('{"suite": "s", "endpoint": "E", "status": 409, "codes": [1]}'), isNull);
    });
  });

  test('Endpoint.untested is empty by default', () {
    expect(route().endpoint.untested, isEmpty);
  });
}
