/// The issue coverage of the tests of an app.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
// The test runner gives the path of the test file only through this class.
// ignore: implementation_imports
import 'package:test_api/src/backend/invoker.dart' show Invoker;

import 'strict_check.dart' show terminalIssues;

/// One response that a test got from an endpoint, with the domain issue codes of the response.
final class CoverageRecord {
  /// Makes a record for the [endpoint], the [status] and the [codes]. [suite] is the path of the test file.
  CoverageRecord({required this.suite, required this.endpoint, required this.status, required List<String> codes})
    : codes = List.unmodifiable([...codes]..sort());

  /// Reads a record from a line of a coverage file. If the line is not a record, gives `null`.
  static CoverageRecord? parse(String line) {
    final Object? json;
    try {
      json = jsonDecode(line);
    } on FormatException {
      return null;
    }
    if (json case {
      'suite': final String suite,
      'endpoint': final String endpoint,
      'status': final int status,
      'codes': final List<Object?> codes,
    } when codes.every((code) => code is String)) {
      return CoverageRecord(suite: suite, endpoint: endpoint, status: status, codes: codes.cast<String>());
    }
    return null;
  }

  /// The path of the test file that sent the request, or a name for the isolate outside a test.
  final String suite;

  /// The name of the endpoint.
  final String endpoint;

  /// The status of the response.
  final int status;

  /// The codes of the domain issues of the response, in sort order.
  final List<String> codes;

  /// The record as one line of JSON.
  String toLine() => jsonEncode({'suite': suite, 'endpoint': endpoint, 'status': status, 'codes': codes});

  @override
  bool operator ==(Object other) => other is CoverageRecord && other.toLine() == toLine();

  @override
  int get hashCode => toLine().hashCode;

  @override
  String toString() => 'CoverageRecord($endpoint, $status, $codes)';
}

/// Records the domain issues that the strict `MkApp` gets from each endpoint.
///
/// `cadence check --issues` reads the records. It compares them with the `issues` and the `untested` of each
/// endpoint. A record has only the domain issues. The implied issues, the internal issues and the issues of an
/// interceptor are not in the records, because the tests of the framework cover them.
///
/// [IssueCoverage.shared] writes the records to the folder `.dart_tool/cadence/issue_coverage/` of the package.
/// Each test file gets its own file of records. The first request of a test file empties its file. Thus a new run
/// of the test file replaces the records of the last run.
final class IssueCoverage {
  /// Makes a coverage that keeps the records only in [records].
  IssueCoverage.memory() : folder = null;

  /// Makes a coverage that also writes the records to the [folder].
  IssueCoverage.files(Directory this.folder);

  /// The coverage that the strict `MkApp` uses by default. It writes to `.dart_tool/cadence/issue_coverage/`.
  static final shared = IssueCoverage.files(Directory('.dart_tool/cadence/issue_coverage'));

  /// The folder of the coverage files, or `null` for a coverage in memory.
  final Directory? folder;

  final _records = <CoverageRecord>{};
  final _started = <String>{};

  /// The records, with no duplicates, in the sequence of the requests.
  List<CoverageRecord> get records => List.unmodifiable(_records);

  /// Records the domain issues of [handled]. [routes] are the routes of the app.
  ///
  /// If the request has no endpoint, or if an interceptor gave the response, this method records nothing.
  void record(Handled handled, List<Route<Object?, Object?>> routes) {
    final suite = _suite();
    final file = _start(suite);
    final trace = handled.trace;
    final name = trace.endpoint;
    if (name == null || trace.terminalNode == Node.intercepted) return;
    final endpoint = routes.firstWhere((route) => route.endpoint.name == name).endpoint;
    final implied = {
      for (final info in endpoint.impliedIssues) info.code,
      RateLimited.info.code,
      QuotaExceeded.info.code,
    };
    final codes = {
      for (final issue in terminalIssues(trace))
        if (issue.kind.visibility != Visibility.internal && !implied.contains(issue.code)) issue.code,
    };
    if (codes.isEmpty) return;
    final record = CoverageRecord(suite: suite, endpoint: name, status: handled.response.status, codes: [...codes]);
    if (_records.add(record)) file?.writeAsStringSync('${record.toLine()}\n', mode: FileMode.append, flush: true);
  }

  /// Gives the file of the [suite], and empties it the first time.
  File? _start(String suite) {
    final folder = this.folder;
    if (folder == null) return null;
    final file = File('${folder.path}/${_fileName(suite)}');
    if (_started.add(suite)) {
      folder.createSync(recursive: true);
      file.writeAsStringSync('');
    }
    return file;
  }

  /// Reads all records in the [folder]. If the folder does not exist, gives an empty list.
  static List<CoverageRecord> read(Directory folder) {
    if (!folder.existsSync()) return const [];
    return [
      for (final entity in folder.listSync()..sort((a, b) => a.path.compareTo(b.path)))
        if (entity is File && entity.path.endsWith('.jsonl'))
          for (final line in entity.readAsLinesSync()) ?CoverageRecord.parse(line),
    ];
  }

  static String _suite() => Invoker.current?.liveTest.suite.path?.replaceAll(r'\', '/') ?? _isolate;

  /// A name for this isolate, for a request outside a test.
  static final _isolate = 'isolate_${pid}_${Random().nextInt(1 << 30)}';

  static String _fileName(String suite) => '${suite.replaceAll(RegExp('[^A-Za-z0-9_.-]'), '_')}.jsonl';
}
