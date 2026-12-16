/// The check that no sink gets a secret of a request.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart' show fail;

import 'mk_app.dart';
import 'mk_request.dart';

/// The start of each canary value that [expectRedacted] sends.
const redactionCanary = 'cadence-canary-';

/// Fails the test if a sink of [app] gets a secret of a request.
///
/// The function sends one request to each route, with a canary value in each place that the redaction of the app
/// covers. It also sends the standard names, so it finds a redaction whose `headers:` or `queryParams:` replaced
/// them:
///
/// - each header of `Redaction.standardHeaders` and of the redaction, for example `authorization` and `x-api-key`;
/// - a cookie;
/// - each query parameter of `Redaction.standardQueryParams` and of the redaction, for example `token`;
/// - one name for each exact, prefix and suffix matcher of `Redaction.headerMatchers` and
///   `Redaction.queryParamMatchers`. A custom matcher has no sample name, so test it in a unit test;
/// - each `SensitiveField` of the body, at any depth: in an object, a list, the values of a map and the variants of
///   a union. The check cannot reach a field inside a `Lazy` rule. A list with `unique` or `uniqueBy` gets two equal
///   items, so the check of duplicates also sees the canary.
///
/// If you give [authenticate], the function sends a second request to each route, with the credentials of
/// [authenticate]. Then the request also goes past the authentication.
///
/// The sinks are the log lines of the app ([MkApp.logs]) and the Data of the trace of each request, after the
/// redaction of the app. If a canary is in a sink, the test fails, and the message names the route, the sink and
/// the canary. The function does not do the checks of strict mode, because most of the requests are not valid.
///
/// Warning: If you give `MkApp(observability:)`, [MkApp.logs] is empty, and the function checks only the traces.
Future<void> expectRedacted<D>(MkApp<D> app, {MkRequest Function(MkRequest request)? authenticate}) async {
  final redaction = app.app.observability.redaction;
  final leaks = <String>[];
  final requestIds = <String>[];
  for (final route in app.app.routes) {
    final endpoint = route.endpoint;
    final requests = [
      _request(endpoint, redaction, credentials: true),
      if (authenticate != null) authenticate(_request(endpoint, redaction, credentials: false)),
    ];
    for (final request in requests) {
      requestIds.add('redacted_${requestIds.length + 1}');
      final sinks = await _sinksOf(app, request, redaction: redaction, requestId: requestIds.last);
      leaks.addAll(_leaksIn(endpoint.name, sinks));
    }
  }
  if (leaks.isEmpty) return;
  fail(
    'expectRedacted found ${leaks.length} secret(s) in a sink:\n${leaks.map((leak) => '  - $leak').join('\n')}\n'
    '${_advice(leaks)}',
  );
}

/// Sends the [request] to the [app], and gives the text of each sink: the new log lines and the trace.
Future<Map<String, String>> _sinksOf<D>(
  MkApp<D> app,
  MkRequest request, {
  required Redaction redaction,
  required String requestId,
}) async {
  final logs = app.logs.length;
  final raw = switch (request.toRaw(codecs: app.app.codecs, versions: app.app.versions, requestId: requestId)) {
    Pass(:final value) => value,
    Fail(:final issues) => fail('expectRedacted: $request does not encode: $issues'),
  };
  final handled = await app.app.handle(raw);
  await handled.afterResponse?.call();
  if (handled.response.body.stream case final stream?) await stream.drain<void>();
  return {
    'the log': app.logs.skip(logs).join('\n'),
    'the trace': '${handled.trace.toData(redaction: redaction)}',
  };
}

/// Gives a line for each canary in the [sinks] of the endpoint [name].
Iterable<String> _leaksIn(String name, Map<String, String> sinks) => [
  for (final MapEntry(key: sink, value: text) in sinks.entries)
    for (final canary in RegExp('$redactionCanary[a-z0-9_./-]+').allMatches(text).map((m) => m[0]).toSet())
      '$name: $sink has ${canary ?? ''}',
];

/// The request to [endpoint] with a canary in each place that [redaction] covers.
///
/// If [credentials] is `false`, the request has no `authorization` header, so a function can add real credentials.
MkRequest _request(Endpoint<Object?> endpoint, Redaction redaction, {required bool credentials}) {
  final path = endpoint.path.replaceAllMapped(RegExp(r':(\w+)'), (match) => 'x');
  final query = [
    for (final name in {
      ...Redaction.standardQueryParams,
      ...redaction.allQueryParams,
      ..._samples(redaction.queryParamMatchers),
    })
      '${Uri.encodeQueryComponent(name)}=${redactionCanary}query-${Uri.encodeQueryComponent(name)}',
  ].join('&');
  final body = endpoint.incoming.body == .none
      ? null
      : (_sensitive(endpoint.incoming.describe().children['body']) ?? const <String, Object?>{});
  var request = MkRequest(endpoint.method, query.isEmpty ? path : '$path?$query', data: body);
  for (final name in {...Redaction.standardHeaders, ...redaction.allHeaders, ..._samples(redaction.headerMatchers)}) {
    if (name == 'cookie' || (!credentials && name == 'authorization')) continue;
    request = request.header(name, '${redactionCanary}header-$name');
  }
  return request.header('cookie', 'session=${redactionCanary}cookie');
}

/// Gives the advice for the [leaks].
///
/// A canary of the body is already in a `SensitiveField`. Thus a rule around the field, or the handler, records it.
String _advice(List<String> leaks) => leaks.any((leak) => leak.contains('${redactionCanary}body'))
    ? 'Mark the field with SensitiveField, or add the name to Redaction(headers:, queryParams:). '
          'A canary of the body is already in a SensitiveField: find the rule around the field (for example Refined, '
          'Many or a custom rule) or the handler that records the value.'
    : 'Mark the field with SensitiveField, or add the name to Redaction(headers:, queryParams:).';

/// Whether the list of [description] refuses two equal items or two items with an equal field.
bool _unique(SchemaDescription description) => description.rules.unique || description.constraints['uniqueBy'] != null;

/// One name that each exact, prefix or suffix matcher of [matchers] finds. A custom matcher gives no name.
Iterable<String> _samples(List<NameMatcher> matchers) => [
  for (final matcher in matchers)
    switch (matcher.kind) {
      'prefix' => '${matcher.text}canary',
      'suffix' => 'canary${matcher.text}',
      'exact' => matcher.text,
      _ => null,
    },
].nonNulls;

/// The Data with a canary in each sensitive field of [description], or `null` if it has no sensitive field.
Object? _sensitive(SchemaDescription? description, {String at = 'body'}) {
  if (description == null) return null;
  if (description.rules.sensitive) return '$redactionCanary$at';
  return switch (description.type) {
    'object' => _sensitiveObject(description, at),
    'list' => switch (_sensitive(description.children.values.firstOrNull, at: '$at.0')) {
      null => null,
      final found => _unique(description) ? [found, found] : [found],
    },
    'map' => switch (_sensitive(description.children['value'], at: '$at.key')) {
      null => null,
      final found => {'key': found},
    },
    'union' => _sensitiveUnion(description, at),
    // A `Lazy` rule describes only its name, so the check cannot reach a field inside it.
    _ => null,
  };
}

/// Gives the sensitive fields of an object, or `null` if it has none.
Object? _sensitiveObject(SchemaDescription description, String at) {
  final fields = {
    for (final MapEntry(:key, :value) in description.children.entries) key: ?_sensitive(value, at: '$at.$key'),
  };
  return fields.isEmpty ? null : fields;
}

/// Gives the first variant of a union with a sensitive field, or `null`.
///
/// A union with a discriminator also needs its value.
Object? _sensitiveUnion(SchemaDescription description, String at) {
  final discriminator = description.rules.discriminator;
  for (final MapEntry(key: name, value: variant) in description.children.entries) {
    if (_sensitive(variant, at: '$at.$name') case final found?) {
      return discriminator is String && found is Map<String, Object?> ? {discriminator: name, ...found} : found;
    }
  }
  return null;
}
