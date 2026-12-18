/// The response of a typed call to an `Endpoint`.
library;

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:treble/treble.dart' as treble;

import 'converters.dart';

/// The answer of the server to a typed call, for each status.
///
/// A `switch` on it has three cases:
///
/// * [Answered]: a documented success with a body that its contract parsed.
/// * [NoBody]: a documented success with no body, for example 204 or 304.
/// * [ProblemResponse]: each status of 400 or more, with its issues.
///
/// A call that gets no usable answer gives an `Err` with a treble failure, not an [EndpointResponse].
sealed class EndpointResponse {
  const EndpointResponse(this.status, this.meta);

  /// The status of the response.
  final int status;

  /// The headers of the response, in the form that a client uses.
  final ResponseMeta meta;
}

/// A documented status with the [body] that the contract of the status parsed.
final class Answered<T> extends EndpointResponse {
  /// Makes the answer.
  const Answered(super.status, super.meta, this.body);

  /// The value that the contract of the status gave.
  final T body;

  @override
  String toString() => 'Answered($status, $body)';
}

/// A documented status with no body: a 204, a 304, or a status with `ResponseSpec.empty`.
final class NoBody extends EndpointResponse {
  /// Makes the answer.
  const NoBody(super.status, super.meta);

  @override
  String toString() => 'NoBody($status)';
}

/// A status of 400 or more, with the [issues] of the problem body.
///
/// If the body is not a cadence problem, for example the HTML page of a gateway, [issues] has one
/// [UnreadableProblem]. Thus a client has one path for each failure that the server reports.
///
/// The name is not `Problem`, because `Problem` of `cadence_contract` renders problems on the server.
final class ProblemResponse extends EndpointResponse {
  /// Makes the problem.
  const ProblemResponse(super.status, super.meta, this.issues, {this.data});

  /// The issues of the problem. There is always at least one.
  final Issues issues;

  /// The Data of the problem body, or `null` if the body is not a cadence problem. It has the `title` and the
  /// `message` of each issue.
  final Map<String, Object?>? data;

  @override
  String toString() => 'ProblemResponse($status, ${[for (final issue in issues) issue.code]})';
}

/// The headers of a response, in the form that a client uses.
final class ResponseMeta {
  /// Makes the meta data.
  const ResponseMeta({
    this.headers = const cadence.Headers.empty(),
    this.requestId,
    this.apiVersion,
    this.replayed = false,
    this.retryAfter,
    this.etag,
    this.location,
    this.deprecation,
    this.sunset,
  });

  /// Reads the meta data of [response] to a request to [uri].
  ///
  /// The [problem] is the Data of a problem body. Its `requestId` applies before the `x-request-id` header.
  factory ResponseMeta.of(treble.Response response, Uri uri, {Map<String, Object?>? problem}) {
    final headers = response.headers;
    final location = headers.first('location');
    return ResponseMeta(
      headers: headers.toCadence(),
      requestId: switch (problem?['requestId']) {
        final String id => id,
        _ => headers.first('x-request-id'),
      },
      apiVersion: headers.first('api-version'),
      replayed: headers.first('idempotent-replayed')?.toLowerCase() == 'true',
      retryAfter: _retryAfterOf(headers.first('retry-after')),
      etag: headers.first('etag'),
      location: _locationOf(uri, location),
      deprecation: headers.first('deprecation'),
      sunset: headers.first('sunset'),
    );
  }

  /// The longest `retry-after` that [ResponseMeta] gives: one year. A longer time in a `Duration` can overflow.
  static const _longestRetryAfter = 31536000;

  /// Gives the time of the `retry-after` header [value], or `null` if it is not a number of seconds.
  ///
  /// A longer time than [_longestRetryAfter], also one that is too large for an `int`, gives that time.
  static Duration? _retryAfterOf(String? value) {
    final text = value?.trim() ?? '';
    if (!RegExp(r'^\d+$').hasMatch(text)) return null;
    final seconds = int.tryParse(text) ?? _longestRetryAfter;
    return Duration(seconds: seconds > _longestRetryAfter ? _longestRetryAfter : seconds);
  }

  /// Gives the [location] header against the [uri] of the request, or `null` if there is no header or it is not a URI.
  static Uri? _locationOf(Uri uri, String? location) => switch (Uri.tryParse(location ?? '')) {
    final Uri parsed? when location != null => uri.resolveUri(parsed),
    _ => null,
  };

  /// All the headers of the response.
  final cadence.Headers headers;

  /// The id of the request, from the problem body or the `x-request-id` header. Show it to the user for a 5xx.
  final String? requestId;

  /// The `api-version` header: the version of the API that answered.
  final String? apiVersion;

  /// Whether the `idempotent-replayed` header is `true`. Then the response is the response to the first request
  /// with the same idempotency key.
  final bool replayed;

  /// The `retry-after` header, if it is a number of seconds.
  final Duration? retryAfter;

  /// The `etag` header.
  final String? etag;

  /// The `location` header, resolved against the address of the request.
  final Uri? location;

  /// The `deprecation` header, if the endpoint is deprecated.
  final String? deprecation;

  /// The `sunset` header: the date after which the endpoint is removed.
  final String? sunset;

  /// Whether the server marked the endpoint as deprecated.
  bool get isDeprecated => deprecation != null || sunset != null;

  @override
  String toString() =>
      'ResponseMeta(requestId: ${requestId ?? 'none'}, etag: ${etag ?? 'none'}, location: ${location ?? 'none'})';
}

/// The failure of a call whose response does not agree with the `Endpoint`.
///
/// The [status] is not a documented status, or the body is not correct for the contract of the status. The
/// [cause] has the issues of the contract, if there are issues.
final class UnexpectedResponse extends treble.HttpFailure {
  /// Makes the failure for the [status] of the [endpoint].
  const UnexpectedResponse(super.message, {required this.endpoint, required this.status, super.cause});

  /// The name of the endpoint.
  final String endpoint;

  /// The status of the response.
  final int status;

  @override
  String toString() => 'UnexpectedResponse($endpoint, $status: $message)';
}

/// An issue with a [code] that the client does not know, from a problem body.
///
/// This is not an error. A newer server can add codes. The issue keeps its pointer and its [params], so a client
/// can show it.
final class UnknownIssue extends DomainIssue {
  /// Makes the issue with the [code], the [params] and the [status] of the problem.
  UnknownIssue(String code, this.params, {required int status})
    : descriptor = IssueInfo<UnknownIssue>(code, status: status);

  @override
  final IssueInfo<UnknownIssue> descriptor;

  @override
  final Map<String, Object?> params;

  @override
  bool operator ==(Object other) => other is UnknownIssue && other.code == code && Data.equals(other.params, params);

  @override
  int get hashCode => code.hashCode;

  @override
  String toString() => 'UnknownIssue($code, $params)';
}

/// The issue of a response with a status of 400 or more whose body is not a cadence problem.
///
/// For example, the HTML page of a gateway with a 502, or `{"message": "Forbidden"}` from API Gateway.
final class UnreadableProblem extends DomainIssue {
  /// Makes the issue for the [status], with the [contentType] and the start of the body.
  const UnreadableProblem(this.status, {this.contentType, this.snippet = ''});

  /// The descriptor of the kind.
  static const info = IssueInfo<UnreadableProblem>('client.unreadable_problem', status: 502);

  @override
  IssueInfo<UnreadableProblem> get descriptor => info;

  @override
  final int status;

  /// The `content-type` header of the response, or `null`.
  final String? contentType;

  /// The first characters of the body, at most 200.
  final String snippet;

  @override
  IssueSource get defaultSource => .upstream;

  @override
  Map<String, Object?> get params => {'status': status, 'contentType': ?contentType, 'snippet': snippet};

  @override
  bool operator ==(Object other) =>
      other is UnreadableProblem &&
      other.status == status &&
      other.contentType == contentType &&
      other.snippet == snippet;

  @override
  int get hashCode => Object.hash(status, contentType, snippet);

  @override
  String toString() => 'UnreadableProblem($status, ${contentType ?? 'no content type'})';
}
