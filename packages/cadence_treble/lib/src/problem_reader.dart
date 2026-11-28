/// Reads the issues of a problem body on a client.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import 'endpoint_response.dart';
import 'issue_catalog.dart';

/// Reads the issues of the problem [data] of a response with the [status].
///
/// If [data] is not a problem with at least one issue, gives `null`. The [catalog] gives the kind of each issue.
/// Each issue keeps its source, pointer and severity.
Issues? issuesOfProblem(int status, Object? data, {IssueCatalog catalog = const IssueCatalog.empty()}) {
  if (data case {'issues': final List<Object?> items} when items.isNotEmpty) {
    final issues = <Issue>[];
    for (final item in items) {
      if (item case {'code': final String code} && final Map<String, Object?> map) {
        issues.add(issueOfData(status, code, map, catalog: catalog));
      }
    }
    return Issues.tryOf(issues);
  }
  return null;
}

/// Makes the issue of one item of a problem, with the [code], for a response with the [status].
Issue issueOfData(
  int status,
  String code,
  Map<String, Object?> item, {
  IssueCatalog catalog = const IssueCatalog.empty(),
}) {
  final params = switch (item['params']) {
    final Map<String, Object?> params => params,
    _ => const <String, Object?>{},
  };
  // The map of the names gives `null` for an unknown name. `byName` throws.
  // ignore: avoid-enum-values-by-index
  final source = IssueSource.values.asNameMap()[item['source']];
  return Issue(
    catalog.kindOf(code, params, status: status),
    source: source,
    at: pathOfPointer(item['pointer'] as String?, source),
    // The map of the names gives `null` for an unknown name. `byName` throws.
    // ignore: avoid-enum-values-by-index
    severity: Severity.values.asNameMap()[item['severity']] ?? .error,
  );
}

/// Gives the issue path of a JSON [pointer] in a problem, for example `/body/lines/0/sku`.
///
/// If the [source] is in the request, the first segment of the pointer is the name of the source. A segment of
/// digits becomes an item index.
IssuePath pathOfPointer(String? pointer, IssueSource? source) {
  var path = source == null ? IssuePath.root : IssuePath.from(source);
  if (pointer == null || pointer.isEmpty) return path;
  var segments = pointer.split('/').skip(1).map((part) => part.replaceAll('~1', '/').replaceAll('~0', '~'));
  if (source != null && source.inRequest && segments.firstOrNull == source.name) segments = segments.skip(1);
  for (final segment in segments) {
    final index = int.tryParse(segment);
    path = path / (index != null && '$index' == segment ? index : segment);
  }
  return path;
}

/// Gives the one issue for a body that is not a cadence problem: an [UnreadableProblem] with the start of the
/// [bytes].
Issues unreadableProblem(int status, String? contentType, List<int> bytes) {
  final text = utf8.decode(bytes.take(800).toList(), allowMalformed: true);
  final runes = text.runes;
  final snippet = runes.length > 200 ? String.fromCharCodes(runes.take(200)) : text;
  return Issues.single(UnreadableProblem(status, contentType: contentType, snippet: snippet));
}
