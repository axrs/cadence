/// The typed call to an `Endpoint` through treble.
library;

import 'dart:typed_data';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:treble/treble.dart' as treble;

import 'cadence_client.dart';
import 'client_retry.dart';
import 'codec_body.dart';
import 'converters.dart';
import 'endpoint_response.dart';
import 'problem_reader.dart';

/// The context of each response body: a newer server can add fields, so the client ignores them.
const _response = ParseContext(ignoreUnknownFields: true);

/// Calls an `Endpoint` with a value of its incoming contract.
extension EndpointClient<I> on Endpoint<I> {
  /// Sends [incoming] to the endpoint through the [client], and reads the response.
  ///
  /// The `toRequest` function of the incoming contract gives the path, the query, the headers and the body. The
  /// body is encoded with [codec], or with the first codec of the client that can encode. The [ifMatch],
  /// [ifNoneMatch] and [accept] values become headers. If you give [fields], the request has `?fields=` with them,
  /// and the response has only these paths. If you give [excludeFields], `?fields=` also has each of them with a `-`
  /// before it, and the response has no such path. The endpoint must allow each path.
  ///
  /// If the endpoint declares `Idempotency.required` or `Idempotency.optional` with a header, the request has
  /// a key: the header of `toRequest`, or [idempotencyKey], or a new key. Each retry of the call has the same key.
  /// The retry policy of the client decides the retries.
  ///
  /// The result is one of these:
  ///
  /// * `Ok` with [Answered] or [NoBody] for a documented status of less than 400.
  /// * `Ok` with [ProblemResponse] for each status of 400 or more.
  /// * `Err` with the treble failure if no response arrived.
  /// * `Err` with [UnexpectedResponse] if the status is not documented, or the body does not agree with the
  ///   contract of the status.
  ///
  /// This method does not throw.
  Future<treble.Result<EndpointResponse>> call(
    CadenceClient client,
    I incoming, {
    String? ifMatch,
    String? ifNoneMatch,
    String? accept,
    cadence.Codec? codec,
    String? idempotencyKey,
    List<String>? fields,
    List<String>? excludeFields,
  }) async {
    final toRequest = this.incoming.toRequest;
    if (toRequest == null) {
      return treble.Err(treble.InvalidRequestFailure('The contract ${this.incoming.name} has no toRequest function.'));
    }
    final ClientRequestParts parts;
    try {
      parts = toRequest(incoming);
    } on Object catch (error) {
      return treble.Err(treble.UnexpectedFailure('The toRequest function of $name threw.', cause: error));
    }
    final path = _fill(parts.path);
    if (path == null) {
      return treble.Err(
        treble.InvalidRequestFailure('A parameter of the path $routeKey has no value, or its value has a dot segment.'),
      );
    }
    var headers = treble.Headers.of(parts.headers).set('accept', accept ?? client.accept);
    if (client.apiVersion case final version?) headers = headers.set('api-version', version);
    if (ifMatch != null) headers = headers.set('if-match', ifMatch);
    if (ifNoneMatch != null) headers = headers.set('if-none-match', ifNoneMatch);
    final keyHeader = switch (idempotency) {
      Idempotency(mode: IdempotencyMode.required || IdempotencyMode.optional, key: HeaderKeySource(:final name)) =>
        name,
      _ => null,
    };
    if (keyHeader != null && !headers.contains(keyHeader)) {
      headers = headers.set(keyHeader, idempotencyKey ?? IdempotencyKey.generate().value);
    } else if (idempotencyKey != null && !headers.contains(Idempotency.defaultHeader)) {
      headers = headers.set(keyHeader ?? Idempotency.defaultHeader, idempotencyKey);
    }
    final hasKey = headers.contains(keyHeader ?? Idempotency.defaultHeader);
    final treble.RequestBody body;
    if (parts.body == null) {
      body = const treble.EmptyBody();
    } else if (codec ?? client.bodyCodec case final encoder?) {
      body = CodecBody(parts.body, encoder);
    } else {
      return const treble.Err(treble.InvalidRequestFailure('The client has no codec that can encode a body.'));
    }
    final request = client.api.request(
      path,
      method: method.toTreble(),
      query: {
        ...parts.query,
        FieldSelection.parameter: ?_selection(fields, excludeFields),
      },
      headers: headers,
      body: body,
    );
    var refreshed = false;
    for (var attempt = 1; ; attempt++) {
      final result = switch (await request.fetch()) {
        treble.Err(:final failure) => treble.Err<EndpointResponse>(failure),
        treble.Ok(value: final response) => _read(client, response, request.uri),
      };
      if (result case treble.Ok(value: ProblemResponse(status: 401)) when !refreshed && client.onUnauthorized != null) {
        refreshed = true;
        if (await _refresh(client)) continue;
        return result;
      }
      final wait = client.retry.retryAfter(result, attempt: attempt, method: method, hasKey: hasKey);
      if (wait == null) return result;
      await client.retry.pause(wait);
    }
  }

  static Future<bool> _refresh(CadenceClient client) async {
    try {
      return await client.onUnauthorized!();
    } on Object {
      return false;
    }
  }

  static final _separator = RegExp(r'[/\\]');

  /// Whether the [piece] is `.` or `..`, also with a path parameter, for example `..;x`.
  static bool _isDotSegment(String piece) {
    final name = switch (piece.indexOf(';')) {
      -1 => piece,
      final semicolon => piece.substring(0, semicolon),
    };
    return name == '.' || name == '..';
  }

  /// Puts the values of [values] into the parameters of the path.
  ///
  /// If a value is missing or empty, gives `null`. If a piece of the value between `/` or `\` is a dot segment, also
  /// gives `null`. A dot segment is `.`, `..`, or one of them with a path parameter, for example `..;x`. The treble
  /// client removes such a piece, and some servers decode `%2F`. Thus the request would go to another endpoint of the upstream, with the credentials of
  /// the service.
  String? _fill(Map<String, String> values) {
    final segments = <String>[];
    for (final segment in path.split('/')) {
      if (!segment.startsWith(':')) {
        segments.add(segment);
        continue;
      }
      final value = values[segment.substring(1)];
      if (value == null || value.isEmpty || value.split(_separator).any(_isDotSegment)) return null;
      segments.add(Uri.encodeComponent(value));
    }
    return segments.join('/');
  }

  treble.Result<EndpointResponse> _read(CadenceClient client, treble.Response response, Uri uri) {
    final status = response.status;
    final contentType = response.headers.first('content-type');
    final decoder = client.codecFor(contentType);
    final data = decoder == null || response.bytes.isEmpty
        ? null
        : decoder.decode(Uint8List.fromList(response.bytes)).valueOrNull;
    final meta = ResponseMeta.of(response, uri, problem: status >= 400 && data is Map<String, Object?> ? data : null);
    if (meta.isDeprecated) client.onDeprecation?.call(name, meta);
    if (status >= 400) {
      final issues = issuesOfProblem(status, data, catalog: client.issues);
      return treble.Ok(
        ProblemResponse(
          status,
          meta,
          issues ?? unreadableProblem(status, contentType, response.bytes),
          data: issues == null ? null : data as Map<String, Object?>,
        ),
      );
    }
    if (status == 304) return treble.Ok(NoBody(status, meta));
    final spec = responses[status];
    if (spec == null) {
      return treble.Err(UnexpectedResponse('The status $status is not documented.', endpoint: name, status: status));
    }
    if (spec.streams) {
      return treble.Err(
        UnexpectedResponse('A streamed response needs a stream call.', endpoint: name, status: status),
      );
    }
    final contract = spec.isByVersion ? _contractByVersion(spec, meta.apiVersion) : spec.contract;
    if (contract == null) return treble.Ok(NoBody(status, meta));
    if (decoder == null) {
      return treble.Err(
        UnexpectedResponse(
          'No codec reads the content type ${contentType ?? 'of the response, because it has none'}.',
          endpoint: name,
          status: status,
        ),
      );
    }
    final decoded = decoder.decode(Uint8List.fromList(response.bytes));
    // Ignore the fields that the contract does not read. A newer server can add fields, and a new field does not
    // break a client.
    return switch (decoded.andThen((data) => contract.parse(data, context: _response))) {
      Pass(:final value) => treble.Ok(Answered<Object?>(status, meta, value)),
      Fail(:final issues) => treble.Err(
        UnexpectedResponse(
          'The body does not agree with the contract ${contract.name}.',
          endpoint: name,
          status: status,
          cause: issues,
        ),
      ),
    };
  }

  static Contract<Object?>? _contractByVersion(ResponseSpec spec, String? version) {
    final scheme = spec.versions.firstOrNull?.$1.scheme;
    final parsed = version == null || scheme == null ? null : ApiVersion.parse(scheme, version).valueOrNull;
    if (parsed != null) {
      if (spec.contractFor(parsed) case final contract?) return contract;
    }
    return spec.versions.lastOrNull?.$2;
  }
}

/// The text of `?fields=` for the [included] and the [excluded] paths, or `null` if there is no path.
String? _selection(List<String>? included, List<String>? excluded) {
  final paths = [
    ...?included,
    for (final path in excluded ?? const <String>[]) '${FieldSelection.excludePrefix}$path',
  ];
  return paths.isEmpty ? null : paths.join(',');
}
