/// Sample requests and responses of an endpoint, for the tests of handlers.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';

import 'mk_request.dart';

/// Gives a request that the incoming contract of [endpoint] accepts, from the description of its rules.
///
/// The request has the method of the endpoint, a path with sampled parameters, and sampled query parameters,
/// headers, cookies and body. The same [seed] gives the same request. `MkRequest.sample` calls this function.
///
/// If the sampler does not know a rule, the result is a `Fail` with `NoSample` at the path of the rule, for example
/// `/query/sku`. If no sample passes the contract in `Sampler.tries` tries, the result is a `Fail` with `NoSample`.
/// This function does not throw.
Checked<MkRequest> sampleRequest(Endpoint<Object?> endpoint, {int seed = 0, int size = 10}) {
  final sampler = Sampler(Random(seed));
  final parts = endpoint.incoming.describe().children;
  for (var i = 0; i < Sampler.tries; i++) {
    final sampled = <String, Object?>{};
    final problems = <Issue>[];
    for (final MapEntry(key: part, value: description) in parts.entries) {
      switch (sampler.data(description, size: size)) {
        case Fail(:final issues):
          problems.addAll([for (final issue in issues) _under(issue, part)]);
        case Pass(:final value):
          sampled[part] = value;
      }
    }
    if (problems case [final first, ...final rest]) return Fail(Issues.of(first, rest: rest));
    final request = _SampleRequest.of(sampled);
    if (endpoint.incoming.parse(request.parts) case Pass()) return Pass(request.toMkRequest(endpoint));
  }
  return Fail(
    Issues.single(NoSample(endpoint.incoming.name, 'no sample request passed the contract in ${Sampler.tries} tries')),
  );
}

/// Gives a value of the response of [endpoint] with the [status], from the rules of its contract.
///
/// For a response that differs by version, give the [version]. The same [seed] gives the same value. Use the value
/// as the result of a fake, or as the expected body of a test.
///
/// If the endpoint documents no response with the [status], or the response has no body, the result is a `Fail`
/// with `NoSample`. This function does not throw.
Checked<Object?> sampleOutgoing(Endpoint<Object?> endpoint, {int status = 200, int seed = 0, ApiVersion? version}) {
  final spec = endpoint.responses[status];
  final contract = version == null ? spec?.contract : spec?.contractFor(version);
  if (contract == null) {
    final reason = spec == null ? 'documents no response with the status $status' : 'has no body for $status';
    return Fail(Issues.single(NoSample(endpoint.name, 'the endpoint $reason')));
  }
  return contract.samples(count: 1, seed: seed).map((values) => values.singleOrNull);
}

/// Gives [issue] under the [part] of the request, for example `/query/sku` or `/body`.
Issue _under(Issue issue, String part) =>
    .new(issue.kind, at: issue.at.segments.fold(IssuePath.root / part, (path, segment) => path.append(segment)));

/// The sampled parts of a request, as texts where the wire has texts.
final class _SampleRequest {
  const _SampleRequest(
    this.path, {
    required this.query,
    required this.headers,
    required this.cookies,
    required this.body,
  });

  /// Makes the parts from the sampled Data of each part of the description.
  factory _SampleRequest.of(Map<String, Object?> sampled) {
    Map<String, Object?> part(String name) => switch (sampled[name]) {
      final Map<String, Object?> values => values,
      _ => const {},
    };
    return _SampleRequest(
      {for (final MapEntry(:key, :value) in part('path').entries) key: _text(value)},
      query: {
        for (final MapEntry(:key, :value) in part('query').entries) key: ?_texts(value),
      },
      headers: {
        for (final MapEntry(:key, :value) in part('headers').entries)
          if (value != null) key.toLowerCase(): [_text(value)],
      },
      cookies: {
        for (final MapEntry(:key, :value) in part('cookies').entries)
          if (value != null) key: _text(value),
      },
      body: sampled.containsKey('body') ? DecodedBody(sampled['body']) : null,
    );
  }

  final Map<String, String> path;
  final Map<String, List<String>> query;
  final Map<String, List<String>> headers;
  final Map<String, String> cookies;
  final DecodedBody? body;

  RequestParts get parts => .new(path: path, query: query, headers: headers, cookies: cookies, body: body);

  /// Makes the request for [endpoint]. A path parameter is `:name` in the path of the endpoint.
  MkRequest toMkRequest(Endpoint<Object?> endpoint) {
    final filled = endpoint.path.replaceAllMapped(
      RegExp(r':(\w+)'),
      (match) => Uri.encodeComponent(path[match[1]] ?? ''),
    );
    final uri = Uri(path: filled, queryParameters: query.isEmpty ? null : query);
    var request = MkRequest(endpoint.method, '$uri', data: body?.data);
    for (final MapEntry(:key, value: values) in headers.entries) {
      for (final value in values) {
        request = request.header(key, value);
      }
    }
    if (cookies.isNotEmpty) {
      request = request.header(
        'cookie',
        [for (final MapEntry(:key, :value) in cookies.entries) '$key=$value'].join('; '),
      );
    }
    return request;
  }

  /// The text of a value on the wire. A text stays as it is. A number or a `bool` becomes its text. Other Data
  /// becomes JSON.
  static String _text(Object? value) => switch (value) {
    final String text => text,
    final num number => '$number',
    final bool flag => '$flag',
    _ => jsonEncode(value),
  };

  /// The texts of a query parameter: one text, or one text for each item of a list. An object or a missing value
  /// gives `null`, and the parameter is not in the query.
  static List<String>? _texts(Object? value) => switch (value) {
    null || Map() => null,
    final List<Object?> items => [for (final item in items) _text(item)],
    _ => [_text(value)],
  };
}
