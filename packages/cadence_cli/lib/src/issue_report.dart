/// The report of `cadence check --issues`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'suggest_issues.dart';

/// The folder of the issue coverage of a service, relative to its package.
const coverageFolder = '.dart_tool/cadence/issue_coverage';

/// The domain issue codes that the tests got from each endpoint: the code, and the test file that gave it first.
typedef Coverage = Map<String, Map<String, String>>;

/// Reads the coverage records of the service in [directory].
///
/// It reads each line of each `.jsonl` file in [coverageFolder]. It ignores a line that is not a record. It also
/// ignores the records of a test file that does not exist now, because they are from an old run. If the folder has
/// no records, it gives `null`.
Coverage? readCoverage(Directory directory) {
  final folder = Directory(p.join(directory.path, coverageFolder));
  if (!folder.existsSync()) return null;
  final records = [
    for (final file in _jsonlFiles(folder))
      for (final line in file.readAsLinesSync()) ?_recordOf(directory, line),
  ];
  if (records.isEmpty) return null;
  final coverage = <String, Map<String, String>>{};
  for (final (:endpoint, :suite, :codes) in records) {
    final given = coverage.putIfAbsent(endpoint, () => {});
    for (final code in codes) {
      given.putIfAbsent(code, () => suite);
    }
  }
  return coverage;
}

/// Gives the `.jsonl` files of the [folder], sorted by path.
List<File> _jsonlFiles(Directory folder) =>
    folder.listSync().whereType<File>().where((file) => file.path.endsWith('.jsonl')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));

/// Gives the record of the [line], or `null` if the line is not a record.
///
/// A record of a test file that does not exist now in [directory] is from an old run. Thus it gives `null`.
({String endpoint, String suite, List<String> codes})? _recordOf(Directory directory, String line) {
  final Object? json;
  try {
    json = jsonDecode(line);
  } on FormatException {
    return null;
  }
  if (json case {
    'suite': final String suite,
    'endpoint': final String endpoint,
    'codes': final List<Object?> codes,
  } when suite.startsWith('isolate_') || File(p.join(directory.path, suite)).existsSync()) {
    return (endpoint: endpoint, suite: suite, codes: codes.whereType<String>().toList());
  }
  return null;
}

/// The declarations of an endpoint that the report needs.
final class DeclaredIssues {
  /// Makes the declarations.
  const DeclaredIssues({required this.declared, required this.documented, required this.untested});

  /// The domain kinds in `issues`, less the implied kinds: the name of the class of each kind, by its code.
  final Map<String, String> declared;

  /// The codes of all documented kinds, with the implied kinds.
  final Set<String> documented;

  /// The kinds in `untested`: the reason of each kind, by its code.
  final Map<String, String> untested;
}

/// Compares the declarations of each endpoint with the [coverage] of the tests and the [found] kinds of the analysis.
///
/// It gives one line for each finding, in the sequence of the [endpoints]:
///
/// - A kind in `issues` that no test gives, and that `untested` does not name.
/// - A kind that a test or the analysis finds, and that the endpoint does not document.
/// - A kind in `untested` that a test gives now.
/// - A kind in `untested` that is not in `issues`.
List<String> issueReport(Map<String, DeclaredIssues> endpoints, Coverage coverage, List<FoundIssue> found) {
  final report = _Report(found, {
    for (final endpoint in endpoints.values) ...endpoint.declared,
    for (final issue in found) issue.code: issue.kind,
  });
  return [
    for (final MapEntry(key: name, value: endpoint) in endpoints.entries)
      ...report.linesOf(name, endpoint, coverage[name] ?? const {}),
  ];
}

/// The lines of the issue report of each endpoint.
final class _Report {
  _Report(this._found, this._names);

  /// The issues that the analysis found.
  final List<FoundIssue> _found;

  /// The name of the kind of each code.
  final Map<String, String> _names;

  /// Gives the name of the kind of the [code] for a line.
  String _kind(String code) => _names[code] == null ? 'the kind of $code' : '${_names[code] ?? code}.info';

  /// Gives the lines of the endpoint [name] with the [endpoint] declarations. The tests [given] the codes.
  List<String> linesOf(String name, DeclaredIssues endpoint, Map<String, String> given) => [
    for (final MapEntry(key: code, value: type) in endpoint.declared.entries)
      if (!given.containsKey(code) && !endpoint.untested.containsKey(code))
        '$name declares $type.info ($code), but no test gives it. Add a test, or add it to $name.untested with '
            'the reason, or remove it from $name.issues',
    for (final MapEntry(key: code, value: source) in _missing(name, endpoint, given).entries)
      'add ${_kind(code)} to $name.issues ($code, $source)',
    for (final code in endpoint.untested.keys)
      if (!endpoint.declared.containsKey(code))
        '$name.untested names $code, but $name.issues does not declare it. Remove it from $name.untested'
      else if (given[code] case final suite?)
        'remove ${_kind(code)} from $name.untested ($code, given by $suite)',
  ];

  /// Gives each code that a test gives or that the analysis finds, and that the [endpoint] does not document.
  ///
  /// The value tells where the code comes from. A test comes before the analysis.
  Map<String, String> _missing(String name, DeclaredIssues endpoint, Map<String, String> given) {
    final missing = <String, String>{
      for (final MapEntry(key: code, value: suite) in given.entries)
        if (!endpoint.documented.contains(code)) code: 'given by $suite',
    };
    for (final issue in _found) {
      if (issue.endpoint == name && !endpoint.documented.contains(issue.code)) {
        missing.putIfAbsent(issue.code, () => 'made at ${issue.path}:${issue.line}');
      }
    }
    return missing;
  }
}
