/// The rules of `tool/gen_reference.dart`: the pages of `documentation/reference` that the code makes.
library;

import 'dart:io';

/// One issue kind, as its source declares it.
final class IssueKindRow {
  /// Makes the row.
  const IssueKindRow({
    required this.name,
    required this.package,
    required this.code,
    required this.status,
    required this.source,
    required this.internal,
    required this.params,
    required this.summary,
  });

  /// The name of the class, for example `NotFound`.
  final String name;

  /// The package that declares the kind, for example `cadence_contract`.
  final String package;

  /// The stable code, for example `cadence.not_found`.
  final String code;

  /// The HTTP status of the kind.
  final int status;

  /// The default source of an issue of the kind, for example `body`, or `null` if the source does not say.
  final String? source;

  /// Whether the client cannot see an issue of the kind.
  final bool internal;

  /// The names of the params. A name that ends with `?` is optional.
  final List<String> params;

  /// The first sentence of the doc comment of the class.
  final String summary;
}

/// The path of the page of the issue kinds, relative to the root of the repository.
const issuesPagePath = 'documentation/reference/issues.md';

final _info = RegExp(r"static const info = IssueInfo<(\w+)>\(\s*'([^']+)',\s*status:\s*(\d+)");
final _classStart = RegExp(r'^(?:final |abstract |base |sealed )*class (\w+)', multiLine: true);
final _paramsGetter = RegExp(r'Map<String, Object\?> get params =>([^;]*);');
final _key = RegExp(r"'(\w+)':\s*(\?)?");
final _fieldParams = RegExp(r'(\w+)\.params');
final _source = RegExp(r'defaultSource => IssueSource\.(\w+)');
final _visibility = RegExp(r'Visibility get visibility => Visibility\.(\w+);');
final _reference = RegExp(r'\[([\w.]+)\]');

/// Gives each issue kind that the libraries of the packages in [root] declare, in the order of the codes.
///
/// A kind is a class with `static const info = IssueInfo<...>(...)`. The rows come from the source, so a new kind
/// is in the result with no other change.
List<IssueKindRow> issueKindsIn(Directory root) {
  final sources = <String, String>{};
  final packages = Directory('${root.path}/packages');
  for (final entity in packages.listSync(recursive: true)) {
    final path = entity.path.replaceAll(r'\', '/');
    if (entity is File && path.endsWith('.dart') && path.contains('/lib/')) {
      sources[path] = entity.readAsStringSync();
    }
  }
  final classes = <String, String>{};
  for (final source in sources.values) {
    for (final (name, body) in _classesOf(source)) {
      classes[name] = body;
    }
  }
  final rows = <IssueKindRow>[];
  for (final MapEntry(key: path, value: source) in sources.entries) {
    final package = path.substring(path.indexOf('/packages/') + '/packages/'.length).split('/').first;
    for (final (name, body) in _classesOf(source)) {
      final info = _info.firstMatch(body);
      if (info == null || info.group(1) != name) continue;
      final start = source.indexOf(body);
      rows.add(
        IssueKindRow(
          name: name,
          package: package,
          code: info.group(2)!,
          status: int.parse(info.group(3)!),
          source: _inherited(body, classes, _source),
          internal: _inherited(body, classes, _visibility) == 'internal',
          params: _paramsOf(body, classes, 0),
          summary: _summaryBefore(source, start),
        ),
      );
    }
  }
  rows.sort((a, b) => a.code.compareTo(b.code));
  return rows;
}

/// Gives the first group of [pattern] in the class [body], or else in the classes that it extends.
String? _inherited(String body, Map<String, String> classes, RegExp pattern) {
  String? current = body;
  for (var depth = 0; current != null && depth < 5; depth++) {
    if (pattern.firstMatch(current) case final match?) return match.group(1);
    final base = RegExp(r'^[^{]*extends (\w+)').firstMatch(current)?.group(1);
    current = base == null ? null : classes[base];
  }
  return null;
}

/// Gives the name and the text of each class of [source]. The text ends where the next class starts.
List<(String, String)> _classesOf(String source) {
  final starts = _classStart.allMatches(source).toList();
  return [
    for (var i = 0; i < starts.length; i++)
      (starts[i].group(1)!, source.substring(starts[i].start, i + 1 < starts.length ? starts[i + 1].start : null)),
  ];
}

/// Gives the names of the params of the class [body]. A `field.params` gives the params of the class of the field.
List<String> _paramsOf(String body, Map<String, String> classes, int depth) {
  final getter = _paramsGetter.firstMatch(body);
  if (getter == null || depth > 2) return const [];
  final expression = getter.group(1)!;
  final names = <String>[];
  void add(String name) {
    if (!names.contains(name) && !names.contains('$name?')) names.add(name);
  }

  for (final key in _key.allMatches(expression)) {
    add(key.group(2) == null ? key.group(1)! : '${key.group(1)}?');
  }
  for (final reference in _fieldParams.allMatches(expression)) {
    final type = RegExp('final (\\w+)\\?? ${reference.group(1)};').firstMatch(body)?.group(1);
    final declared = type == null ? null : classes[type];
    if (declared != null) _paramsOf(declared, classes, depth + 1).forEach(add);
  }
  return names;
}

/// Gives the first sentence of the doc comment that ends just before [offset] in [source].
String _summaryBefore(String source, int offset) {
  final lines = source.substring(0, offset).trimRight().split('\n').reversed;
  final comment = <String>[];
  for (final line in lines) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('///')) break;
    comment.insert(0, trimmed.substring(3).trim());
  }
  final text = comment.takeWhile((line) => line.isNotEmpty).join(' ');
  final end = text.indexOf('. ');
  final sentence = end < 0 ? text : text.substring(0, end + 1);
  return sentence.replaceAll('|', r'\|').replaceAllMapped(_reference, (match) => '`${match.group(1)}`');
}

/// Gives the Markdown of the page of the issue kinds.
String issuesPage(List<IssueKindRow> rows) {
  final out = StringBuffer()
    ..writeln('# Issue kinds')
    ..writeln()
    ..writeln(
      'Each issue kind of the cadence packages: its code, its status, its params and whether a client can see '
      'it. `tool/gen_reference.dart` writes this page from the code. Do not change it. This page describes '
      'cadence 0.1, a pre-release.',
    )
    ..writeln()
    ..writeln(
      'An internal kind goes to the logs only. The client gets `cadence.internal` with status 500 in its place. A '
      'param with `?` is not in each problem. The source is the part of the request that the issue names when the '
      'code does not give one: `Any` means that the code always gives it. See [Checked and issues](../concepts/checked-and-issues.md).',
    );
  final packages = {for (final row in rows) row.package}.toList()..sort();
  for (final package in packages) {
    out
      ..writeln()
      ..writeln('## `$package`')
      ..writeln()
      ..writeln('| Code | Status | Kind | Params | Source | What it means |')
      ..writeln('|---|---|---|---|---|---|');
    for (final row in rows.where((row) => row.package == package)) {
      final params = row.params.isEmpty ? 'None' : row.params.map((name) => '`$name`').join(', ');
      final code = row.internal ? '`${row.code}` (internal)' : '`${row.code}`';
      out.writeln(
        '| $code | ${row.status} | `${row.name}` | $params | ${row.source ?? 'Any'} | ${row.summary} |',
      );
    }
  }
  return out.toString();
}

/// One node of the decision diagram, as the enum `Node` declares it.
typedef NodeRow = ({String name, String phase, String wireName, String summary});

/// The path of the page of the decision nodes, relative to the root of the repository.
const nodesPagePath = 'documentation/reference/nodes.md';

/// The path of the enum `Node`, relative to the root of the repository.
const _nodeSource = 'packages/cadence/lib/src/trace/node.dart';

/// The declaration of the app that controls each node, by its wire name. The enum does not hold it, so this map
/// does. A node that is not in the map makes a problem in [referenceProblems].
const nodeHooks = {
  'is_service_available': '`SystemPolicy.isServiceAvailable`, and the `begin` of the unit of work',
  'is_uri_too_long': '`RequestLimits.uriLength`',
  'are_headers_too_large': '`RequestLimits.headerBytes`',
  'resolve_version': '`VersionPolicy`',
  'is_method_implemented': '`SystemPolicy.knownMethods`',
  'route_matched': 'The routes of `App.build`',
  'is_rate_limited': '`RateLimits` and `Endpoint.rateLimits`',
  'is_method_allowed': 'The routes of the path',
  'is_method_options': 'The engine, and `SecurityPolicy.cors`',
  'is_method_trace': '`SystemPolicy.allowTrace`',
  'intercepted': 'An `Interceptor` that does not call `next`',
  'is_authorized': '`Endpoint.authentication`, `Endpoint.access` and the `Authenticator`',
  'is_content_too_large': '`Endpoint.maxBodyBytes`, else `RequestLimits.bodyBytes`',
  'is_content_type_accepted': '`Endpoint.consumes` and the codecs',
  'from_content': '`RequestContract.read` and the codec',
  'is_precondition_required': '`Endpoint.preconditions`',
  'is_forbidden': '`ensureAuthorized` of the handler',
  'is_paid': '`ensurePaid` of the handler',
  'has_accept': 'The codecs, and `SystemPolicy.strictAccept`',
  'accept_matches': 'The codecs, and `SystemPolicy.strictAccept`',
  'check_idempotency': '`Endpoint.idempotency` and the `IdempotencyStore`',
  'has_accept_language': 'The locale of `IssueMessages`',
  'has_accept_encoding': '`CompressionInterceptor`',
  'missing': '`ResourceHandler.load`',
  'moved_permanently': '`ResourceHandler.load`',
  'moved_temporarily': '`ResourceHandler.load`',
  'gone_permanently': '`ResourceHandler.load`',
  'has_if_match': 'The `etag` of the resource',
  'has_if_unmodified_since': 'The `lastModified` of the resource',
  'has_if_none_match': 'The `etag` of the resource',
  'has_if_modified_since': 'The `lastModified` of the resource',
  'handle': '`ActionHandler.handle`',
  'handle_missing': '`ResourceHandler.handleMissing`',
  'handle_found': '`ResourceHandler.handleFound`',
  'is_done': '`Reply.accepted`',
  'see_other': '`Reply.seeOther`',
  'has_multiple_choices': '`Reply.multipleChoices`',
  'to_content': 'The negotiated codec and the response contract',
  'settle': '`App.build(work:, commitWhen:)` and the `OutboxStore`',
  'safety_net': 'The engine. It catches each exception',
};

final _node = RegExp(r"^\s*(\w+)\(Phase\.(\w+), '(\w+)'\)[,;]", multiLine: true);

/// Gives each node of the enum `Node` in [root], in the order of the enum.
List<NodeRow> nodesIn(Directory root) {
  final source = File('${root.path}/$_nodeSource').readAsStringSync();
  return [
    for (final match in _node.allMatches(source))
      (
        name: match.group(1)!,
        phase: match.group(2)!,
        wireName: match.group(3)!,
        summary: _commentBefore(source, match.start),
      ),
  ];
}

/// Gives the doc comment that ends just before [offset] in [source], on one line.
String _commentBefore(String source, int offset) {
  final comment = <String>[];
  for (final line in source.substring(0, offset).trimRight().split('\n').reversed) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('///')) break;
    comment.insert(0, trimmed.substring(3).trim());
  }
  return comment.join(' ').replaceAll('|', r'\|').replaceAllMapped(_reference, (match) => '`${match.group(1)}`');
}

/// Gives the Markdown of the page of the decision nodes.
String nodesPage(List<NodeRow> rows) {
  final out = StringBuffer()
    ..writeln('# Decision nodes')
    ..writeln()
    ..writeln(
      'Each node of the decision diagram, and each step that cadence adds to it, in the order of the engine. '
      '`tool/gen_reference.dart` writes this page from the code. Do not change it. This page describes cadence '
      '0.1, a pre-release.',
    )
    ..writeln()
    ..writeln(
      'The wire name is the name in traces, logs and metrics, for example the `terminalNode` of a summary line. '
      'The hook is the declaration of the app that controls the node. See '
      '[the request flow](../concepts/request-flow.md).',
    );
  for (final phase in {for (final row in rows) row.phase}) {
    out
      ..writeln()
      ..writeln('## `Phase.$phase`')
      ..writeln()
      ..writeln('| Wire name | `Node` | What it asks, and its status | Hook |')
      ..writeln('|---|---|---|---|');
    for (final row in rows.where((row) => row.phase == phase)) {
      out.writeln(
        '| `${row.wireName}` | `${row.name}` | ${row.summary} | ${nodeHooks[row.wireName] ?? 'None'} |',
      );
    }
  }
  return out.toString();
}

/// Gives a problem for each page of [root] that is not equal to the page that the code makes.
List<String> referenceProblems(Directory root) {
  final nodes = nodesIn(root);
  final problems = [
    for (final node in nodes)
      if (!nodeHooks.containsKey(node.wireName))
        'The node ${node.wireName} has no hook in `nodeHooks` of tool/src/reference_rules.dart.',
  ];
  for (final (path, expected) in [
    (issuesPagePath, issuesPage(issueKindsIn(root))),
    (nodesPagePath, nodesPage(nodes)),
  ]) {
    final page = File('${root.path}/$path');
    if (!page.existsSync() || page.readAsStringSync().replaceAll('\r\n', '\n') != expected) {
      problems.add('$path is not equal to the code. Run `dart run tool/gen_reference.dart`.');
    }
  }
  return problems;
}
