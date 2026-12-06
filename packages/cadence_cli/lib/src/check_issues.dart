part of 'check_command.dart';

/// Writes each kind that a handler can give and that its endpoint does not document, from the [documented] codes.
Future<void> _suggest(IssueFinder finder, StringSink out, Object? documented, {required Directory directory}) async {
  switch (await finder(lintFolders(directory))) {
    case Fail(:final issues):
      out.writeln('--suggest-issues could not run: ${issues.first.kind.code}.');
    case Pass(value: final found):
      final missing = _undocumentedKinds(documented, found);
      if (missing.isEmpty) {
        out.writeln('--suggest-issues: each endpoint documents the kinds that its handler can give.');
        return;
      }
      out.writeln('--suggest-issues found ${missing.length} kind(s) that an endpoint does not document:');
      for (final issue in missing) {
        final path = p.relative(issue.path, from: p.absolute(directory.path));
        out.writeln(
          '  - add ${issue.kind}.info to ${issue.endpoint}.issues (${issue.code}, made at $path:${issue.line})',
        );
      }
  }
}

/// Gives the [found] issues whose kinds their endpoint does not document. The [documented] codes come from the runner.
Iterable<FoundIssue> _undocumentedKinds(Object? documented, List<FoundIssue> found) {
  final codes = <String, Set<String>>{
    if (documented is Map<String, Object?>)
      for (final MapEntry(:key, :value) in documented.entries)
        key: {if (value is List<Object?>) ...value.whereType<String>()},
  };
  return <String, FoundIssue>{
    for (final issue in found)
      if (codes[issue.endpoint] case final known? when !known.contains(issue.code))
        '${issue.endpoint} ${issue.code}': issue,
  }.values;
}

/// Gives the declared, the documented and the untested issues of each endpoint, from the [result] of the runner.
Map<String, DeclaredIssues> _endpointsOf(Map<String, Object?> result) {
  final declared = _names(result['declared']);
  final untested = _names(result['untested']);
  return {
    for (final MapEntry(:key, :value) in _codes(result['documented']).entries)
      key: DeclaredIssues(declared: declared[key] ?? const {}, documented: value, untested: untested[key] ?? const {}),
  };
}

/// Gives the issues that the [finder] found in the handlers, with paths relative to the [directory].
///
/// If the analysis cannot run, writes why and gives an empty list.
Future<List<FoundIssue>> _foundIssues(IssueFinder finder, StringSink out, Directory directory) async {
  switch (await finder(lintFolders(directory))) {
    case Fail(:final issues):
      out.writeln('--issues: the analysis of the handlers could not run: ${issues.first.kind.code}.');
      return const [];
    case Pass(:final value):
      final base = p.absolute(directory.path);
      return [
        for (final issue in value)
          FoundIssue(
            endpoint: issue.endpoint,
            kind: issue.kind,
            code: issue.code,
            path: p.relative(issue.path, from: base),
            line: issue.line,
          ),
      ];
  }
}

/// Writes the report of `--issues` from the [result] of the runner, and gives the number of findings.
///
/// If there is no coverage, it tells the developer to run `dart test`, and gives 1.
Future<int> _issues(
  IssueFinder finder,
  StringSink out,
  Map<String, Object?> result, {
  required Directory directory,
}) async {
  final coverage = readCoverage(directory);
  if (coverage == null) {
    out.writeln('--issues: there are no records of issue coverage in $coverageFolder. Run dart test first.');
    return 1;
  }
  final found = await _foundIssues(finder, out, directory);
  final lines = issueReport(_endpointsOf(result), coverage, found);
  if (lines.isEmpty) {
    out.writeln('--issues: the issues of each endpoint agree with the tests and the handlers.');
    return 0;
  }
  out.writeln('--issues found ${lines.length} problem(s) in the issues of the endpoints:');
  for (final line in lines) {
    out.writeln('  - $line');
  }
  return lines.length;
}

Map<String, Set<String>> _codes(Object? value) => {
  if (value is Map<String, Object?>)
    for (final MapEntry(:key, value: codes) in value.entries)
      key: {if (codes is List<Object?>) ...codes.whereType<String>()},
};

Map<String, Map<String, String>> _names(Object? value) => {
  if (value is Map<String, Object?>)
    for (final MapEntry(:key, value: names) in value.entries)
      key: {
        if (names is Map<String, Object?>)
          for (final MapEntry(key: code, value: name) in names.entries)
            if (name is String) code: name,
      },
};
