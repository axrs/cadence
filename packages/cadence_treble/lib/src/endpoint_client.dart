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
import 'multipart_parts.dart';
import 'problem_reader.dart';

/// The context of each response body: a newer server can add fields, so the client ignores them.
const _response = ParseContext(ignoreUnknownFields: true);

/// The context of a response of a text-only codec, for example XML. Each value is a text, as in a form.
const _textResponse = ParseContext(coercion: Coercion.fromText, ignoreUnknownFields: true);

/// The options of one call of [EndpointClient.call].
typedef _CallOptions = ({
  String? ifMatch,
  String? ifNoneMatch,
  String? accept,
  cadence.Codec? codec,
  String? idempotencyKey,
  List<String>? fields,
  List<String>? excludeFields,
});

/// Calls an `Endpoint` with a value of its incoming contract.
extension EndpointClient<I> on Endpoint<I> {
  /// Sends [incoming] to the endpoint through the [client], and reads the response.
  ///
  /// The `toRequest` function of the incoming contract gives the path, the query, the headers and the body. The
  /// body is encoded with [codec]. If you give no [codec], the body is encoded with the first codec of the client
  /// that can encode a media type of the `consumes` of the endpoint. If the endpoint has no `consumes`, any codec of
  /// the client that can encode agrees. If no codec agrees and the endpoint consumes `multipart/form-data`, the
  /// body is a multipart body: a `DataFile` becomes a file part. A [codec] with the media type
  /// `multipart/form-data` also gives a multipart body. The [ifMatch],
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
    final options = (
      ifMatch: ifMatch,
      ifNoneMatch: ifNoneMatch,
      accept: accept,
      codec: codec,
      idempotencyKey: idempotencyKey,
      fields: fields,
      excludeFields: excludeFields,
    );
    return _partsOf(incoming).flatMap((found) => _call(client, found, options));
  }

  /// Gives the parts of the request of the [value], and the path with the parameters filled.
  treble.Result<(ClientRequestParts, String)> _partsOf(I value) {
    final toRequest = incoming.toRequest;
    if (toRequest == null) {
      return treble.Err(treble.InvalidRequestFailure('The contract ${incoming.name} has no toRequest function.'));
    }
    final ClientRequestParts parts;
    try {
      parts = toRequest(value);
    } on Object catch (error) {
      return treble.Err(treble.UnexpectedFailure('The toRequest function of $name threw.', cause: error));
    }
    if (_unsendable(parts) case final message?) return treble.Err(treble.InvalidRequestFailure(message));
    final path = _fill(parts.path);
    if (path == null) {
      return treble.Err(
        treble.InvalidRequestFailure('A parameter of the path $routeKey has no value, or its value has a dot segment.'),
      );
    }
    return treble.Ok((parts, path));
  }

  /// Gives the message for the first query parameter of the [parts] that the client cannot send, or `null`.
  String? _unsendable(ClientRequestParts parts) {
    for (final MapEntry(:key, :value) in parts.query.entries) {
      if (value is UnsendableText) return 'The query parameter $key of $name cannot be sent: ${value.reason}';
    }
    return null;
  }

  /// Sends the request of the [found] parts and path through the [client], with the [options] of the call.
  Future<treble.Result<EndpointResponse>> _call(
    CadenceClient client,
    (ClientRequestParts, String) found,
    _CallOptions options,
  ) async {
    final (parts, path) = found;
    final headers = _headersOf(client, parts, options);
    final hasKey = headers.contains(_keyHeader ?? Idempotency.defaultHeader);
    return _bodyOf(client, parts, options.codec).flatMap((body) {
      final request = client.api.request(
        path,
        method: method.toTreble(),
        query: {
          ...parts.query,
          FieldSelection.parameter: ?_selection(options.fields, options.excludeFields),
        },
        headers: headers,
        body: body,
      );
      return _send(client, request, hasKey: hasKey);
    });
  }

  /// The header of the idempotency key, if the endpoint declares a required or optional key in a header.
  String? get _keyHeader => switch (idempotency) {
    Idempotency(mode: IdempotencyMode.required || IdempotencyMode.optional, key: HeaderKeySource(:final name)) => name,
    _ => null,
  };

  /// Gives the headers of the request: the headers of the [parts], and the headers of the [client] and [options].
  ///
  /// If the endpoint declares a key header, the headers have a key. The key is the header of the parts, the key of
  /// the options, or a new key.
  treble.Headers _headersOf(CadenceClient client, ClientRequestParts parts, _CallOptions options) {
    var headers = treble.Headers.of(parts.headers).set('accept', options.accept ?? client.accept);
    if (client.apiVersion case final version?) headers = headers.set('api-version', version);
    if (options.ifMatch case final ifMatch?) headers = headers.set('if-match', ifMatch);
    if (options.ifNoneMatch case final ifNoneMatch?) headers = headers.set('if-none-match', ifNoneMatch);
    final keyHeader = _keyHeader;
    final key = options.idempotencyKey;
    if (keyHeader != null && !headers.contains(keyHeader)) {
      return headers.set(keyHeader, key ?? IdempotencyKey.generate().value);
    }
    if (key != null && !headers.contains(Idempotency.defaultHeader)) {
      return headers.set(keyHeader ?? Idempotency.defaultHeader, key);
    }
    return headers;
  }

  /// Gives the body of the [parts], encoded with the [codec], or with the codec of the [client] for the endpoint.
  ///
  /// If no codec of the client agrees and the endpoint consumes `multipart/form-data`, gives a multipart body.
  treble.Result<treble.RequestBody> _bodyOf(CadenceClient client, ClientRequestParts parts, cadence.Codec? codec) {
    if (parts.body == null) return const treble.Ok(treble.EmptyBody());
    if (codec ?? _encoderOf(client) case final encoder?) return _encodedWith(encoder, parts.body);
    if (_accepted?.contains(cadence.MediaType.multipart.essence) ?? false) return multipartOf(parts.body);
    return treble.Err(treble.InvalidRequestFailure(_noEncoder));
  }

  /// Gives the [body] encoded with the [codec]. A codec of `multipart/form-data` gives a multipart body.
  static treble.Result<treble.RequestBody> _encodedWith(cadence.Codec codec, Object? body) =>
      codec.mediaType.essence == cadence.MediaType.multipart.essence
      ? multipartOf(body)
      : treble.Ok(CodecBody(body, codec));

  /// The media types of the `consumes` of the endpoint, as essences in lower case, or `null` if it has none.
  Set<String>? get _accepted => switch (consumes) {
    null => null,
    final types => {for (final type in types) cadence.MediaType.tryParse(type)?.essence ?? type.toLowerCase()},
  };

  /// Gives the first codec of the [client] that can encode a media type of the `consumes` of the endpoint.
  ///
  /// If the endpoint has no `consumes`, gives the first codec of the client that can encode.
  cadence.Codec? _encoderOf(CadenceClient client) {
    final accepted = _accepted;
    if (accepted == null) return client.bodyCodec;
    for (final codec in client.codecs) {
      if (codec.canEncode && accepted.contains(codec.mediaType.essence)) return codec;
    }
    return null;
  }

  /// The text of the failure when no codec of the client can encode the body of the endpoint.
  String get _noEncoder => switch (consumes) {
    null => 'The client has no codec that can encode a body.',
    final types => 'The client has no codec that can encode a body of $name as ${(types.toList()..sort()).join(', ')}.',
  };

  /// Sends the [request] through the [client], and reads the response.
  ///
  /// After a `401`, the client refreshes its credentials one time. The retry policy of the client decides the
  /// retries. The [hasKey] value tells if the request has an idempotency key.
  Future<treble.Result<EndpointResponse>> _send(
    CadenceClient client,
    treble.Request request, {
    required bool hasKey,
  }) async {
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
    final decoder = client.codecFor(response.headers.first('content-type'));
    final data = decoder == null || response.bytes.isEmpty
        ? null
        : decoder.decode(Uint8List.fromList(response.bytes)).valueOrNull;
    final meta = ResponseMeta.of(response, uri, problem: status >= 400 && data is Map<String, Object?> ? data : null);
    if (meta.isDeprecated) client.onDeprecation?.call(name, meta);
    if (status >= 400) return treble.Ok(_problemOf(client, response, meta: meta, data: data));
    if (status == 304) return treble.Ok(NoBody(status, meta));
    return _answer(response, meta, decoder);
  }

  /// Gives the problem of the [response] with a status of 400 or more, from its [data].
  ///
  /// The catalog of the [client] and the issues that the endpoint declares give the kinds.
  ProblemResponse _problemOf(
    CadenceClient client,
    treble.Response response, {
    required ResponseMeta meta,
    required Object? data,
  }) {
    final status = response.status;
    final issues = issuesOfProblem(status, data, catalog: client.issues.forEndpoint(this));
    return ProblemResponse(
      status,
      meta,
      issues ?? unreadableProblem(status, response.headers.first('content-type'), response.bytes),
      data: issues == null ? null : data as Map<String, Object?>,
    );
  }

  /// Reads the [response] with a status of less than 400 with the contract of its status and the [decoder].
  treble.Result<EndpointResponse> _answer(treble.Response response, ResponseMeta meta, cadence.Codec? decoder) {
    final status = response.status;
    final spec = responses[status];
    if (spec == null) return _unexpected('The status $status is not documented.', status);
    if (spec.streams) return _unexpected('A streamed response needs a stream call.', status);
    final contract = spec.isByVersion ? _contractByVersion(spec, meta.apiVersion) : spec.contract;
    if (contract == null) return treble.Ok(NoBody(status, meta));
    if (decoder == null) {
      final type = response.headers.first('content-type') ?? 'of the response, because it has none';
      return _unexpected('No codec reads the content type $type.', status);
    }
    // Ignore the fields that the contract does not read. A newer server can add fields, and a new field does not
    // break a client. A text-only codec gives texts, so read its numbers and booleans from the text, as the server
    // reads such a body.
    final parsed = decoder
        .decode(Uint8List.fromList(response.bytes))
        .andThen((data) => contract.parse(data, context: decoder.textOnly ? _textResponse : _response));
    return switch (parsed) {
      Pass(:final value) => treble.Ok(Answered<Object?>(status, meta, value)),
      Fail(:final issues) => _unexpected('The body does not agree with the contract ${contract.name}.', status, issues),
    };
  }

  /// Gives an `Err` with [UnexpectedResponse] for the [status], with the [message] and the [cause].
  treble.Result<EndpointResponse> _unexpected(String message, int status, [Object? cause]) =>
      treble.Err(UnexpectedResponse(message, endpoint: name, status: status, cause: cause));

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
