/// The rules of `tool/gen_reference.dart`: the pages of `documentation/reference` that the code makes.
library;

import 'dart:io';

import 'import_rules.dart';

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
final _source = RegExp(r'defaultSource => (?:IssueSource)?\.(\w+)');
final _visibility = RegExp(r'Visibility get visibility => (?:Visibility)?\.(\w+);');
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
    // `split` always gives one item or more, so the list is not empty.
    // ignore: avoid-unsafe-collection-methods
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
      // The loop keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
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
    add(key.group(2) == null ? key.group(1)! : '${key.group(1) ?? ''}?');
  }
  for (final reference in _fieldParams.allMatches(expression)) {
    final type = RegExp('final (\\w+)\\?? ${reference.group(1) ?? ''};').firstMatch(body)?.group(1);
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
  return sentence.replaceAll('|', r'\|').replaceAllMapped(_reference, (match) => '`${match.group(1) ?? ''}`');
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
      'code does not give one: `Any` means that the code always gives it. An app with a namespace, '
      '`App.build(namespace: "shop")`, gives each `cadence.` code with its namespace, for example `shop.not_found`. '
      'See [Checked and issues](../concepts/checked-and-issues.md).',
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
  'has_dot_segments': '`RequestLimits.allowDotSegments`, and `Route.allowDotSegments`',
  'is_overloaded': '`RequestLimits.inFlight`, and `Route.neverShed`',
  'is_method_options': 'The engine, and `SecurityPolicy.cors`',
  'is_method_trace': '`SystemPolicy.allowTrace`',
  'intercepted': 'An `Interceptor` that does not call `next`',
  'is_cross_site_write': '`SecurityPolicy.crossSite` and an `Authenticator` that `ReadsCookies`',
  'is_authorized': '`Endpoint.authentication`, `Endpoint.access` and the `Authenticator`',
  'is_content_too_large': '`Endpoint.maxBodyBytes`, else `RequestLimits.bodyBytes`',
  'is_content_type_accepted': '`Endpoint.consumes` and the codecs',
  'from_content': '`RequestContract.read` and the codec',
  'is_precondition_required': '`Endpoint.preconditions`',
  'is_forbidden': '`ensureAuthorized` of the handler',
  'is_paid': '`ensurePaid` of the handler',
  'is_feature_on': '`Endpoint.flag` and `App.build(flags:)`',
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

final _node = RegExp(r"^\s*(\w+)\((?:Phase)?\.(\w+), '(\w+)'\)[,;]", multiLine: true);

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
  return comment.join(' ').replaceAll('|', r'\|').replaceAllMapped(_reference, (match) => '`${match.group(1) ?? ''}`');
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

/// One command of the `cadence` command line, as its usage text gives it.
typedef CommandRow = ({List<String> forms, String description, List<(String, String)> options});

/// The path of the page of the commands, relative to the root of the repository.
const cliPagePath = 'documentation/reference/cli.md';

/// The path of the usage text of the command line, relative to the root of the repository.
const _usageSource = 'packages/cadence_cli/lib/src/cli_help.dart';

/// Gives each command of the usage text of `cadence` in [root], in the order of the text.
///
/// The text has one line for each form of a command, with two spaces before it. The description and the options
/// follow with more spaces. A line that starts with `--` starts an option. A line with more spaces continues the
/// line before it.
List<CommandRow> commandsIn(Directory root) {
  final source = File('${root.path}/$_usageSource').readAsStringSync();
  final start = source.indexOf("const usage = '''");
  final text = source.substring(start, source.indexOf("''';", start));
  final lines = text.split('\n').skipWhile((line) => line.trim() != 'Commands:').skip(1);
  final rows = <CommandRow>[];
  List<String>? forms;
  var description = StringBuffer();
  var options = <(String, String)>[];
  void flush() {
    if (forms != null && (description.isNotEmpty || options.isNotEmpty)) {
      rows.add((forms: forms!, description: description.toString().trim(), options: options));
      forms = null;
      description = StringBuffer();
      options = [];
    }
  }

  for (final line in lines) {
    if (line.trim().isEmpty) continue;
    final indent = line.length - line.trimLeft().length;
    final trimmed = line.trim();
    if (indent == 2) {
      flush();
      final parts = trimmed.split(RegExp(r'\s{2,}'));
      // `split` always gives one item or more, so the list is not empty.
      // ignore: avoid-unsafe-collection-methods
      (forms ??= []).add(parts.first);
      if (parts.length > 1) description.write('${parts.skip(1).join(' ')} ');
    } else if (trimmed.startsWith('--')) {
      final parts = trimmed.split(RegExp(r'\s{2,}'));
      // `split` always gives one item or more, so the list is not empty.
      // ignore: avoid-unsafe-collection-methods
      options.add((parts.first, parts.skip(1).join(' ')));
    } else if (options.isNotEmpty) {
      final (name, text) = options.removeLast();
      options.add((name, '$text $trimmed'.trim()));
    } else {
      description.write('$trimmed ');
    }
  }
  flush();
  return rows;
}

/// Gives a problem for each option of [rows] with no text.
///
/// Two or more spaces divide the name of an option from its text. If the usage has one space only, the name gets
/// the text, and the row of the page has an empty column.
List<String> usageProblems(List<CommandRow> rows) => [
  for (final row in rows)
    for (final (name, text) in row.options)
      if (text.isEmpty)
        // A command always has one form or more.
        // ignore: avoid-unsafe-collection-methods
        'The option `$name` of `cadence ${row.forms.first}` has no text in $_usageSource. Put two or more spaces '
            'between the option and its text.',
];

/// Gives the [text] of the usage on one line, with each placeholder such as `<name>` in a code span.
String _prose(String text) => text
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAllMapped(RegExp(r'<[^<>\s]+>'), (match) => '`${match.group(0) ?? ''}`');

/// Gives the form of a command with one form, or else the words that each form of the command starts with.
String _heading(List<String> forms) {
  if (forms.length == 1) return forms.single;
  // A command always has one form or more.
  // ignore: avoid-unsafe-collection-methods
  final words = forms.first.split(' ');
  var common = words.length;
  for (final form in forms.skip(1)) {
    final other = form.split(' ');
    var same = 0;
    // The loop keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    while (same < common && same < other.length && other[same] == words[same]) {
      same++;
    }
    common = same;
  }
  return words.take(common).join(' ');
}

/// Gives the Markdown of the page of the commands.
String cliPage(List<CommandRow> rows) {
  final out = StringBuffer()
    ..writeln('# The `cadence` command')
    ..writeln()
    ..writeln(
      'Each command of `cadence` and its options. `tool/gen_reference.dart` writes this page from the usage text '
      'of `cadence_cli`, which `cadence` writes with no command. Do not change it. This page describes cadence '
      '0.1, a pre-release.',
    )
    ..writeln()
    ..writeln(
      'Run each command in the folder of the service. Most commands read [`cadence.yaml`](cadence-yaml.md). The '
      'exit code is 0 for success, 1 for a problem, 64 for a wrong command or option, and 78 for a problem in '
      '`cadence.yaml`.',
    )
    ..writeln()
    ..writeln(
      '`cadence <command> --help`, `cadence <command> -h` and `cadence help <command>` write the help of one '
      'command. `cadence --help` writes the help of each command. `cadence --version` writes the version of '
      '`cadence_cli`, and the version of each cadence package in the `pubspec.lock` of the service.',
    )
    ..writeln()
    ..writeln(
      'Commands such as `create`, `dev` and `upgrade` start `dart`. They use the `dart` that runs `cadence`, else the '
      'variable `DART`, else the first `dart` on the `PATH`. On Windows, they start `dart.exe` with no shell, also '
      'behind the `dart.bat` of Flutter. If they find only a batch file, they refuse an argument with `&`, `|`, `<`, '
      '`>`, `^`, `%` or `"`, because `cmd.exe` reads it. Then set `DART` to the path of `dart.exe`.',
    );
  for (final row in rows) {
    out
      ..writeln()
      ..writeln('## `cadence ${_heading(row.forms)}`')
      ..writeln();
    if (row.forms.length > 1) {
      out
        ..writeln('```sh')
        ..writeAll([for (final form in row.forms) 'cadence $form\n'])
        ..writeln('```')
        ..writeln();
    }
    out.writeln(_prose(row.description));
    if (row.options.isNotEmpty) {
      out
        ..writeln()
        ..writeln('| Option | What it does |')
        ..writeln('|---|---|');
      for (final (name, text) in row.options) {
        out.writeln('| `$name` | ${_prose(text).replaceAll('|', r'\|')} |');
      }
    }
  }
  return out.toString();
}

/// The path of the page of the policies, the headers and the metrics, relative to the root of the repository.
const runtimePagePath = 'documentation/reference/policies-headers-metrics.md';

/// The policy classes of the page, by the path of their library, relative to `packages/`.
const _policies = {
  'SystemPolicy': 'cadence/lib/src/app/system_policy.dart',
  'SecurityPolicy': 'cadence/lib/src/app/security_policy.dart',
  'RequestLimits': 'cadence/lib/src/app/security_policy.dart',
  'Cors': 'cadence/lib/src/app/cors.dart',
  'VersionPolicy': 'cadence/lib/src/version/version_policy.dart',
  'PagingPolicy': 'cadence/lib/src/paging/cursors.dart',
  'IdempotencyPolicy': 'cadence/lib/src/idempotency/idempotency_key.dart',
  'RetryPolicy': 'cadence/lib/src/support/retry_policy.dart',
  'WorkOptions': 'cadence/lib/src/work/work_options.dart',
  'RelayOptions': 'cadence/lib/src/server/relay_worker.dart',
  'LogPolicy': 'cadence/lib/src/telemetry/request_summary.dart',
  'Observability': 'cadence/lib/src/telemetry/request_summary.dart',
  'TracePolicy': 'cadence/lib/src/trace/trace_sampling.dart',
};

/// One setting of a policy: its name, its default, and the first sentence of the doc comment of its field.
typedef PolicySetting = ({String name, String? defaultValue, String summary});

/// Gives the settings of each policy of [_policies] in [root], from the parameters of its first constructor.
Map<String, List<PolicySetting>> policiesIn(Directory root) => {
  for (final MapEntry(key: name, value: path) in _policies.entries)
    name: _settingsOf(File('${root.path}/packages/$path').readAsStringSync(), name),
};

List<PolicySetting> _settingsOf(String source, String name) {
  // Each policy of the table has its class in the file. If not, the tool must stop.
  // ignore: avoid-unsafe-collection-methods
  final body = _classesOf(source).firstWhere((entry) => entry.$1 == name).$2;
  final open = body.indexOf(
    RegExp(
      '(?:const )?$name'
      r'(?:\.\w+)?\(\{',
    ),
  );
  if (open < 0) return const [];
  final start = body.indexOf('{', open);
  final parameters = body.substring(start + 1, _closing(body, start));
  final settings = <PolicySetting>[];
  for (final parameter in _splitTopLevel(parameters)) {
    final match = RegExp(
      r'^(?:required\s+)?(?:[\w<>?]+\s+)?(?:this\.)?(\w+)(?:\s*=\s*([\s\S]+))?$',
    ).firstMatch(parameter.trim());
    if (match == null) continue;
    final field = match.group(1)!;
    final initial =
        match.group(2) ??
        RegExp(
          '$field = $field '
          r'\?\? ([^,;{]+)',
        ).firstMatch(body)?.group(1);
    final declaration =
        RegExp('final [^;=]+ $field;').firstMatch(body) ??
        RegExp(
          r'[\w<>?]+ get '
          '$field'
          r'\b',
        ).firstMatch(body);
    settings.add((
      name: field,
      defaultValue: initial?.replaceAll(RegExp(r'\s+'), ' ').replaceFirst(RegExp(r'^const '), ''),
      summary: declaration == null ? '' : _summaryBefore(body, declaration.start),
    ));
  }
  return settings;
}

/// Gives the index of the bracket that closes the bracket at [open] in [text].
int _closing(String text, int open) {
  var depth = 0;
  for (var i = open; i < text.length; i++) {
    final char = text[i];
    if ('([{'.contains(char)) depth++;
    if (')]}'.contains(char) && --depth == 0) return i;
  }
  return text.length;
}

/// Splits [text] at each comma that is not in brackets or in a string.
List<String> _splitTopLevel(String text) {
  final parts = <String>[];
  var depth = 0;
  String? quote;
  var start = 0;
  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (quote != null) {
      if (char == quote) quote = null;
    } else if (char == "'" || char == '"') {
      quote = char;
    } else if ('([{'.contains(char)) {
      depth++;
    } else if (')]}'.contains(char)) {
      depth--;
    } else if (char == ',' && depth == 0) {
      parts.add(text.substring(start, i));
      start = i + 1;
    }
  }
  if (text.substring(start).trim().isNotEmpty) parts.add(text.substring(start));
  return parts;
}

/// One standard metric: its name, its kind, its dimensions and the first sentence of its doc comment.
typedef MetricRow = ({String field, String name, List<String> dimensions, String summary});

const _metricsSource = 'packages/cadence/lib/src/telemetry/standard_metrics.dart';

/// Gives each standard metric of `StandardMetrics` in [root]: each constant whose doc comment names its kind.
List<MetricRow> metricsIn(Directory root) {
  final source = File('${root.path}/$_metricsSource').readAsStringSync();
  final rows = <MetricRow>[];
  for (final match in RegExp(r"static const (\w+) = '([^']+)';").allMatches(source)) {
    final summary = _summaryBefore(source, match.start);
    if (!RegExp(r'a (counter|histogram|gauge)').hasMatch(summary)) continue;
    final field = match.group(1)!;
    final dimensions = <String>[];
    // A `Metric` can also come from the dot shorthand `.new(`.
    for (final use in RegExp('(?:_count\\(|(?:Metric|\\.new)\\(\\s*)$field,').allMatches(source)) {
      final open = source.indexOf('{', use.end);
      for (final key in _key.allMatches(source.substring(open, _closing(source, open)))) {
        if (!dimensions.contains(key.group(1))) dimensions.add(key.group(1)!);
      }
    }
    rows.add((field: field, name: match.group(2)!, dimensions: dimensions, summary: summary));
  }
  return rows;
}

/// What each header does. The keys are in lower case. A header that the code uses and that is not here makes a
/// problem in [referenceProblems]. A key that is not in the code also makes a problem.
const headerNotes = {
  'accept': ('Request', 'Chooses the codec of the response. `406` only with `SystemPolicy.strictAccept`'),
  'accept-ranges': ('Response', '`bytes` on a `RawPayload` with a length and a strong tag: it accepts `Range`'),
  'accept-encoding': (
    'Request',
    'Chooses the compression of `CompressionInterceptor`, or a copy of `StaticFiles(precompressed:)`',
  ),
  'accept-language': ('Request', 'Chooses the language of the messages of the issues'),
  'access-control-allow-credentials': ('Response', 'CORS: `Cors.allow(credentials: true)`'),
  'access-control-allow-headers': ('Response', 'CORS: the answer to a preflight, from `Cors.allowHeaders`'),
  'access-control-allow-methods': ('Response', 'CORS: the answer to a preflight, the methods of the path'),
  'access-control-allow-origin': ('Response', 'CORS: the origin, when `Cors.origins` allows it'),
  'access-control-expose-headers': ('Response', 'CORS: the headers that a script can read, from `Cors.exposeHeaders`'),
  'access-control-max-age': ('Response', 'CORS: how long a browser keeps a preflight, from `Cors.maxAge`'),
  'access-control-request-method': ('Request', 'CORS: the method of a preflight'),
  'allow': ('Response', 'The methods of the path, with `405` and with `OPTIONS`'),
  'api-version': ('Both', 'The API version of the request, and the version of the response. See `VersionPolicy`'),
  'authorization': ('Request', 'The credentials for the `Authenticator`'),
  'cache-control': ('Response', 'From the `CachePolicy` of the endpoint. `no-store` for an authenticated response'),
  'cadence-debug': (
    'Request',
    'A signed value that keeps the trace of the request. An app with a namespace reads `<namespace>-debug`. See `DebugHeader`',
  ),
  'content-encoding': (
    'Response',
    'The compression of `CompressionInterceptor`, or the coding of a copy of a static file',
  ),
  'content-language': ('Response', 'The language of the messages of a problem'),
  'connection': ('Response', '`close` after a `408`: the client did not send the whole body'),
  'content-range': ('Response', 'The range of a `206` or of each part of a list, or `bytes */<size>` with `416`'),
  'content-security-policy': ('Response', 'From `SecurityPolicy`'),
  'content-type': ('Both', 'The codec of the body'),
  'cookie': ('Request', 'The cookies of the request. The redaction removes it from the logs'),
  'cross-origin-opener-policy': ('Response', 'From `SecurityPolicy`'),
  'cross-origin-resource-policy': ('Response', 'From `SecurityPolicy`'),
  'deprecation': ('Response', 'The endpoint, a field or the version is deprecated'),
  'etag': ('Response', 'The entity tag of a resource'),
  'host': ('Request', 'The dev tools accept only `localhost`, `127.0.0.1` or `[::1]`, against DNS rebinding'),
  'idempotency-key': ('Request', 'The key of `Endpoint.idempotency`. `IdempotencyPolicy` can change the name'),
  'idempotent-replayed': ('Response', 'The response is a replay of an earlier response'),
  'last-event-id': (
    'Request',
    'The id of the last Server-Sent Event that a browser read. `RequestContext.lastEventId`',
  ),
  'if-match': ('Request', 'A precondition on the entity tag. `412` if it does not agree'),
  'if-modified-since': ('Request', 'A condition on the last change. `304` if no change'),
  'if-none-match': ('Request', 'A condition on the entity tag. `304` or `412` if it agrees'),
  'if-range': ('Request', 'A condition on `Range`: the strong tag or the `Last-Modified` date of the body'),
  'if-unmodified-since': ('Request', 'A precondition on the last change. `412` after a later change'),
  'last-modified': ('Response', 'The time of the last change of a resource'),
  'link': ('Response', 'The links of a page of a list, for example `rel="next"`'),
  'location': ('Response', 'The URL of a new resource, or of a redirect'),
  'origin': ('Request', 'CORS: the origin of a browser request'),
  'range': (
    'Request',
    'Ranges of bytes of a `RawPayload`: `206`, `multipart/byteranges` for a list, `416` out of the body',
  ),
  'ratelimit': ('Response', 'The remaining requests of the rate limit'),
  'ratelimit-policy': ('Response', 'The policies of the rate limits of the endpoint'),
  'referrer-policy': ('Response', 'From `SecurityPolicy`'),
  'retry-after': ('Response', 'When to try again, with `429` or `503`'),
  'sec-fetch-site': ('Request', 'The dev tools refuse `cross-site`, so a page of another site cannot call them'),
  'set-cookie': ('Response', 'One header for each cookie of `Reply.cookie`, from `SetCookie`'),
  'strict-transport-security': ('Response', 'HSTS, for an HTTPS request to a host that is not local'),
  'sunset': ('Response', 'The date after which the version or the field stops'),
  'traceparent': ('Request', 'The W3C trace of the caller. The spans of the request join it'),
  'tracestate': ('Request', 'The W3C data of the vendors of the trace. `ctx.trace` keeps it for the outbound calls'),
  'upgrade': ('Request', '`websocket` opens a socket endpoint. A `GET` with no upgrade gets `426`'),
  'vary': ('Response', 'The request headers that changed the response'),
  'www-authenticate': ('Response', 'The scheme of the authentication, with `401`'),
  'x-content-type-options': ('Response', 'From `SecurityPolicy`'),
  'x-request-id': ('Both', 'The id of the request. The engine takes it only with `trustRequestIdHeader`'),
};

final _headerUse = RegExp(r"\.(?:first|values|contains|add|set|reset|withHeader|header)\(\s*'([A-Za-z][A-Za-z0-9-]*)'");

/// Gives each header that `cadence` and `cadence_contract` read or write with the API of the headers, or that the
/// CORS defaults name, in lower case.
Set<String> headersIn(Directory root) {
  final names = <String>{};
  for (final package in ['cadence', 'cadence_contract']) {
    for (final entity in Directory('${root.path}/packages/$package/lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();
      names.addAll([for (final match in _headerUse.allMatches(source)) match.group(1)!.toLowerCase()]);
      if (entity.path.replaceAll(r'\', '/').endsWith('/app/cors.dart')) {
        for (final set in RegExp(r'static const default\w+Headers = \{([^}]*)\}').allMatches(source)) {
          names.addAll([for (final name in RegExp(r"'([a-z0-9-]+)'").allMatches(set.group(1)!)) name.group(1)!]);
        }
      }
    }
  }
  return names;
}

/// Gives the Markdown of the page of the policies, the headers and the metrics.
String runtimePage(Map<String, List<PolicySetting>> policies, List<MetricRow> metrics) {
  final out = StringBuffer()
    ..writeln('# Policies, headers and metrics')
    ..writeln()
    ..writeln(
      'The defaults of each policy, each header that cadence reads or writes, and each standard metric. '
      '`tool/gen_reference.dart` writes this page from the code. Do not change it. This page describes cadence '
      '0.1, a pre-release.',
    )
    ..writeln()
    ..writeln('## Policies')
    ..writeln()
    ..writeln('Each setting is a parameter of the constructor. A setting with no default is required, or `null`.');
  for (final MapEntry(key: name, value: settings) in policies.entries) {
    out
      ..writeln()
      ..writeln('### `$name`')
      ..writeln()
      ..writeln('| Setting | Default | What it is |')
      ..writeln('|---|---|---|');
    for (final setting in settings) {
      final value = setting.defaultValue == null ? 'None' : '`${setting.defaultValue!.replaceAll('|', r'\|')}`';
      out.writeln('| `${setting.name}` | $value | ${setting.summary} |');
    }
  }
  out
    ..writeln()
    ..writeln('## Headers')
    ..writeln()
    ..writeln('| Header | Direction | What it does |')
    ..writeln('|---|---|---|');
  for (final MapEntry(key: name, value: (direction, text)) in headerNotes.entries) {
    out.writeln('| `$name` | $direction | $text |');
  }
  out
    ..writeln()
    ..writeln('## Standard metrics')
    ..writeln()
    ..writeln(
      'Give a `MetricExport` to `Observability(metrics:)`, and the app records these metrics for each request. See '
      '[metrics and health](../operations/metrics-and-health.md).',
    )
    ..writeln()
    ..writeln('| Metric | Dimensions | What it measures | `StandardMetrics` |')
    ..writeln('|---|---|---|---|');
  for (final row in metrics) {
    final dimensions = row.dimensions.map((name) => '`$name`').join(', ');
    out.writeln('| `${row.name}` | $dimensions | ${row.summary} | `${row.field}` |');
  }
  return out.toString();
}

/// One rule of `cadence_lints`, as its `LintCode` declares it.
typedef LintRow = ({String name, String severity, String problem, String fix, String finds, String? quickFix});

/// The path of the page of the lint rules, relative to the root of the repository.
const lintsPagePath = 'documentation/reference/lints.md';

/// Gives each rule of `cadence_lints` in [root], in the order of the names.
///
/// A rule is a class with `static const code = LintCode(...)`. The severity is `info` when the code gives none, as
/// for `LintCode`. A quick fix comes from `registerFixForRule` in the plugin.
List<LintRow> lintsIn(Directory root) {
  final folder = Directory('${root.path}/packages/cadence_lints/lib/src');
  final files = [
    for (final entity in folder.listSync())
      if (entity is File) entity.readAsStringSync(),
  ];
  final fixes = <String, String>{
    for (final source in files)
      for (final match in RegExp(r'registerFixForRule\((\w+)\.code, (\w+)\.new\)').allMatches(source))
        match.group(1)!: match.group(2)!,
  };
  final rows = <LintRow>[];
  for (final source in files) {
    for (final (name, body) in _classesOf(source)) {
      final start = body.indexOf('static const code = LintCode(');
      if (start < 0) continue;
      final open = body.indexOf('(', start);
      final declaration = body.substring(open + 1, _closing(body, open));
      final parts = _splitTopLevel(declaration).map((part) => part.trim()).toList();
      String text(String part) =>
          [for (final literal in RegExp(r"'((?:[^'\\]|\\.)*)'").allMatches(part)) literal.group(1)!].join();
      String? named(String key) => [
        for (final part in parts)
          if (part.startsWith('$key:')) part.substring(key.length + 1),
      ].firstOrNull;
      rows.add((
        // Each rule of a lint has its name and its problem first.
        // ignore: avoid-unsafe-collection-methods
        name: text(parts[0]),
        severity: (RegExp(r'(?:DiagnosticSeverity)?\.(\w+)').firstMatch(named('severity') ?? '')?.group(1) ?? 'INFO')
            .toLowerCase(),
        // Each rule of a lint has its name and its problem first.
        // ignore: avoid-unsafe-collection-methods
        problem: text(parts[1]),
        fix: text(named('correctionMessage') ?? ''),
        finds: _paragraphBefore(source, source.indexOf(body)),
        quickFix: fixes[name],
      ));
    }
  }
  rows.sort((a, b) => a.name.compareTo(b.name));
  return rows;
}

/// Gives the doc comment that ends just before [offset] in [source], with no first paragraph, as Markdown.
String _paragraphBefore(String source, int offset) {
  final comment = <String>[];
  for (final line in source.substring(0, offset).trimRight().split('\n').reversed) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('///')) break;
    comment.insert(0, trimmed.length > 3 ? trimmed.substring(4) : '');
  }
  return comment.skipWhile((line) => line.isNotEmpty).join('\n').trim();
}

/// Gives the [text] with `<` and `>` as entities, so that Markdown does not read a tag.
String _escaped(String text) => text.replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('|', r'\|');

/// Gives the Markdown of the page of the lint rules.
String lintsPage(List<LintRow> rows) {
  final out = StringBuffer()
    ..writeln('# Lint rules')
    ..writeln()
    ..writeln(
      'Each rule of `cadence_lints`, with its severity and its fix. `tool/gen_reference.dart` writes this page '
      'from the code. Do not change it. This page describes cadence 0.1, a pre-release.',
    )
    ..writeln()
    ..writeln(
      'Each rule is on when the plugin is on. To turn a rule off, set it to `false` in the `diagnostics` of the '
      'plugin in `analysis_options.yaml`. See the [`cadence_lints` README](../../packages/cadence_lints/README.md).',
    )
    ..writeln()
    ..writeln('| Rule | Severity | Message | Fix |')
    ..writeln('|---|---|---|---|');
  for (final row in rows) {
    out.writeln(
      '| [`${row.name}`](#${row.name}) | ${row.severity} | ${_escaped(row.problem)} | ${_escaped(row.fix)} |',
    );
  }
  for (final row in rows) {
    out
      ..writeln()
      ..writeln('## ${row.name}')
      ..writeln()
      ..writeln(row.finds);
    if (row.quickFix case final fix? when !row.finds.contains('`$fix`')) {
      out
        ..writeln()
        ..writeln('The quick fix `$fix` makes the change in the IDE.');
    }
  }
  return out.toString();
}

/// One package of the workspace, as its `pubspec.yaml` gives it.
typedef PackageRow = ({String name, String description, List<String> uses});

/// The path of the map of the packages, relative to the root of the repository.
const packagesPagePath = 'documentation/reference/packages.md';

/// Gives each package in `packages/` of [root], in the order of the names, with the cadence packages that it
/// depends on.
List<PackageRow> packagesIn(Directory root) {
  final rows = <PackageRow>[];
  for (final folder in Directory('${root.path}/packages').listSync().whereType<Directory>()) {
    final pubspec = File('${folder.path}/pubspec.yaml');
    if (!pubspec.existsSync()) continue;
    final lines = pubspec.readAsLinesSync();
    String field(String key) =>
        lines.firstWhere((line) => line.startsWith('$key:'), orElse: () => '$key: ').substring(key.length + 1).trim();
    final dependencies = lines
        .skipWhile((line) => line != 'dependencies:')
        .skip(1)
        .takeWhile((line) => line.startsWith('  ') || line.trim().isEmpty);
    rows.add((
      name: field('name'),
      description: field('description'),
      uses: [
        for (final line in dependencies)
          if (RegExp(r'^  (cadence\w*):').firstMatch(line) case final match?) match.group(1)!,
      ],
    ));
  }
  rows.sort((a, b) => a.name.compareTo(b.name));
  return rows;
}

/// Gives the Markdown of the map of the packages.
String packagesPage(List<PackageRow> rows) {
  final out = StringBuffer()
    ..writeln('# The packages')
    ..writeln()
    ..writeln(
      'Each package of cadence, the cadence packages that it depends on, and the imports that it must not use. '
      '`tool/gen_reference.dart` writes this page from each `pubspec.yaml` and from the rules of '
      '`tool/check_imports.dart`. Do not change it. This page describes cadence 0.1, a pre-release.',
    )
    ..writeln()
    ..writeln(
      'The rules keep the core free of a runtime: `cadence_contract` runs in a browser or in Flutter, and `cadence` '
      'runs on each runtime. See [the architecture](../concepts/architecture.md#the-packages).',
    )
    ..writeln()
    ..writeln('| Package | What it has | Depends on | Must not import |')
    ..writeln('|---|---|---|---|');
  for (final row in rows) {
    final uses = row.uses.isEmpty ? 'None' : row.uses.map((name) => '`$name`').join(', ');
    final forbidden = forbiddenFor(row.name);
    final banned = forbidden.isEmpty ? 'None' : forbidden.map((uri) => '`$uri`').join(', ');
    out.writeln('| `${row.name}` | ${_escaped(row.description)} | $uses | $banned |');
  }
  out
    ..writeln()
    ..writeln(
      'An app that shares its contracts has two packages. Its `_contracts` package must not import its `_service` '
      'package, so that a client can use the contracts with no server code.',
    );
  return out.toString();
}

/// Gives a problem for each page of [root] that is not equal to the page that the code makes.
List<String> referenceProblems(Directory root) {
  final nodes = nodesIn(root);
  final used = headersIn(root);
  final everything = [
    for (final entity in Directory('${root.path}/packages').listSync(recursive: true))
      if (entity is File && entity.path.endsWith('.dart') && entity.path.replaceAll(r'\', '/').contains('/lib/'))
        entity.readAsStringSync().toLowerCase(),
  ].join('\n');
  final problems = [
    ...usageProblems(commandsIn(root)),
    for (final header in used)
      if (!headerNotes.containsKey(header))
        'The header $header has no note in `headerNotes` of tool/src/reference_rules.dart.',
    for (final header in headerNotes.keys)
      if (!everything.contains("'$header'")) 'The header $header of `headerNotes` is not in the code.',
    for (final node in nodes)
      if (!nodeHooks.containsKey(node.wireName))
        'The node ${node.wireName} has no hook in `nodeHooks` of tool/src/reference_rules.dart.',
  ];
  for (final (path, expected) in [
    (issuesPagePath, issuesPage(issueKindsIn(root))),
    (nodesPagePath, nodesPage(nodes)),
    (cliPagePath, cliPage(commandsIn(root))),
    (runtimePagePath, runtimePage(policiesIn(root), metricsIn(root))),
    (lintsPagePath, lintsPage(lintsIn(root))),
    (packagesPagePath, packagesPage(packagesIn(root))),
  ]) {
    final page = File('${root.path}/$path');
    if (!page.existsSync() || page.readAsStringSync().replaceAll('\r\n', '\n') != expected) {
      problems.add('$path is not equal to the code. Run `dart run tool/gen_reference.dart`.');
    }
  }
  return problems;
}
