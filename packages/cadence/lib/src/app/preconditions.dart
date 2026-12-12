part of 'app.dart';

/// Checks the contract of the payload of [reply] with `ResponseSpec.byVersion`.
///
/// If the response of the status is by version, the payload must have the contract of the [version]. Otherwise
/// gives a `ContractViolation` with the name of the expected contract. For a different response, gives `null`.
Issues? _versionMismatch(Endpoint<Object?> endpoint, Reply reply, ApiVersion version) {
  if (reply case Respond(:final status, payload: Contracted(:final contract))) {
    final spec = endpoint.responses[status];
    if (spec == null || !spec.isByVersion) return null;
    final expected = spec.contractFor(version);
    if (expected?.name == contract.name) return null;
    return Issues.single(
      ContractViolation(expected?.name ?? 'none in the version $version', direction: .outgoing),
      hint: Because(
        'The response $status of ${endpoint.name} in the version $version has the contract ${contract.name}.',
      ),
    );
  }
  return null;
}

/// The nodes `has_if_match` and `has_if_unmodified_since` for a [resource] (RFC 9110, section 13.2.2).
///
/// The method records the nodes that do not fail. If a precondition fails, it gives the node and the `412` issues.
///
/// - `If-Match` uses the strong comparison. `*` matches each resource. A value that does not parse fails. The tag of
///   a compressed body, for example `"v1-gzip"`, also matches `"v1"`.
/// - If there is no `If-Match`, `If-Unmodified-Since` fails if the resource changed after the date. A date that
///   does not parse, or a resource with no time of the last change, makes the engine ignore the header.
(Node, Issues)? _ifMatch(TraceRecorder trace, RawRequest request, _Version resource) {
  if (!_has(request, 'if-match')) {
    trace.visit(.hasIfMatch, .no);
    return _ifUnmodifiedSince(trace, request, resource.lastModified);
  }
  if (!_tagMatches(request, 'if-match', resource.etag, strong: true)) {
    return (Node.hasIfMatch, _preconditionFailed('If-Match'));
  }
  trace
    ..visit(.hasIfMatch, .pass)
    ..visit(.hasIfUnmodifiedSince, .skipped);
  return null;
}

/// The node `has_if_unmodified_since`, if the request has no `If-Match`. It fails if the resource changed after
/// the date.
(Node, Issues)? _ifUnmodifiedSince(TraceRecorder trace, RawRequest request, DateTime? lastModified) {
  if (!_has(request, 'if-unmodified-since')) {
    trace.visit(.hasIfUnmodifiedSince, .no);
    return null;
  }
  final date = tryParseHttpDate(request.header('if-unmodified-since')!);
  if (date == null || lastModified == null) {
    trace.visit(.hasIfUnmodifiedSince, .skipped);
    return null;
  }
  if (_wholeSeconds(lastModified).isAfter(date)) {
    return (Node.hasIfUnmodifiedSince, _preconditionFailed('If-Unmodified-Since'));
  }
  trace.visit(.hasIfUnmodifiedSince, .pass);
  return null;
}

/// The nodes `has_if_none_match` and `has_if_modified_since` for a [resource] (RFC 9110, section 13.2.2).
///
/// The method records the nodes that let the request continue, and then gives `null`. Else it gives the node and:
///
/// - the `412` issues, if the method is not `GET` or `HEAD`.
/// - `null` issues for a `304`.
///
/// `If-None-Match` uses the weak comparison, and the tag of a compressed body also matches. `*` matches each
/// resource. If the request has `If-None-Match`, the engine ignores `If-Modified-Since`. The engine uses
/// `If-Modified-Since` only for `GET` and `HEAD`.
(Node, Issues?)? _ifNoneMatch(TraceRecorder trace, RawRequest request, _Version resource) {
  if (!_has(request, 'if-none-match')) {
    trace.visit(.hasIfNoneMatch, .no);
    return _ifModifiedSince(trace, request, resource.lastModified);
  }
  if (_tagMatches(request, 'if-none-match', resource.etag, strong: false)) {
    return (Node.hasIfNoneMatch, _isRead(request) ? null : _preconditionFailed('If-None-Match'));
  }
  trace
    ..visit(.hasIfNoneMatch, .pass)
    ..visit(.hasIfModifiedSince, .skipped);
  return null;
}

/// The node `has_if_modified_since`, if the request has no `If-None-Match`. A resource that did not change after
/// the date gives a `304`.
(Node, Issues?)? _ifModifiedSince(TraceRecorder trace, RawRequest request, DateTime? lastModified) {
  if (!_has(request, 'if-modified-since')) {
    trace.visit(.hasIfModifiedSince, .no);
    return null;
  }
  final date = tryParseHttpDate(request.header('if-modified-since')!);
  if (!_isRead(request) || date == null || lastModified == null) {
    trace.visit(.hasIfModifiedSince, .skipped);
    return null;
  }
  if (!_wholeSeconds(lastModified).isAfter(date)) return (Node.hasIfModifiedSince, null);
  trace.visit(.hasIfModifiedSince, .pass);
  return null;
}

/// The entity tag and the time of the last change of a resource.
typedef _Version = ({String? etag, DateTime? lastModified});

/// Whether a tag in the header [name] of [request] matches the [etag] of the resource.
///
/// `*` matches each resource. A value that does not parse, or a resource with no tag, does not match. The tag of a
/// compressed body, for example `"v1-gzip"`, also matches `"v1"`.
bool _tagMatches(RawRequest request, String name, String? etag, {required bool strong}) {
  final value = request.headers.values(name).join(', ').trim();
  if (value == '*') return true;
  final (current, tags) = (etag == null ? null : EntityTag.tryParse(etag), EntityTag.tryParseList(value));
  if (current == null || tags == null) return false;
  return tags.any(strong ? current.strongMatchAnyCoding : current.weakMatchAnyCoding);
}

/// Whether the method of [request] is `GET` or `HEAD`.
bool _isRead(RawRequest request) => request.method == HttpMethod.get || request.method == HttpMethod.head;

/// The `304` response for a node of [_ifNoneMatch]. The response has the [validators] and no body.
///
/// A `304` has the headers that a `200` has for the same request. Thus it also has `Vary: Accept`.
Handled _notModified(Node node, Headers validators, TraceRecorder trace) {
  trace.visit(node, .yes);
  final response = RawResponse(status: 304, headers: validators.add('vary', 'Accept'));
  return Handled(response, trace.finish(status: 304, terminalNode: node));
}

/// Gives [time] in UTC with no fractions of a second. An HTTP date has no fractions of a second.
DateTime _wholeSeconds(DateTime time) =>
    .fromMillisecondsSinceEpoch(time.millisecondsSinceEpoch ~/ 1000 * 1000, isUtc: true);

/// `true` if the request has the header [name] with a value that is not blank.
bool _has(RawRequest request, String name) => request.header(name)?.trim().isNotEmpty ?? false;

/// The `412` issue for the [header].
Issues _preconditionFailed(String header) =>
    .single(PreconditionFailed(header), at: IssuePath.header / header.toLowerCase());

/// The `ETag` header and the `Last-Modified` header for the [etag] and the [lastModified] time of a resource.
Headers _validators(String? etag, DateTime? lastModified) {
  var headers = const Headers.empty();
  if (etag != null) headers = headers.add('etag', etag);
  if (lastModified != null) headers = headers.add('last-modified', formatHttpDate(lastModified));
  return headers;
}

/// Runs a gate of the handler, and gives its issues, or `null` if it passed.
Future<Issues?> _gate(FutureOr<Checked<void>> Function() gate) async => (await gate()).issuesOrNull;

/// The `428` issues if [request] does not have the conditional header that [preconditions] needs, or `null`.
///
/// The node checks only that the header is there and is not blank. The PRECONDITION phase compares its value.
Issues? _missingPrecondition(RawRequest request, Preconditions preconditions) {
  bool has(String name) => request.header(name)?.trim().isNotEmpty ?? false;
  // The engine ignores an `If-Unmodified-Since` that is not an HTTP date (RFC 9110). Thus such a header does not
  // meet the requirement.
  final since = request.header('if-unmodified-since');
  final hasDate = since != null && tryParseHttpDate(since) != null;
  return switch (preconditions) {
    .ifMatchRequired when !has('if-match') => _ifMatchRequired(null),
    .ifMatchOrUnmodifiedSinceRequired when !has('if-match') && !hasDate => _ifMatchRequired(
      has('if-unmodified-since')
          ? 'Send If-Match, or If-Unmodified-Since with an HTTP date, for example Sun, 06 Nov 1994 08:49:37 GMT.'
          : 'Send If-Match or If-Unmodified-Since.',
    ),
    .none || .ifMatchRequired || .ifMatchOrUnmodifiedSinceRequired => null,
  };
}

/// Gives the `428` issue at the header `If-Match`, with the [reason] as its hint.
Issues _ifMatchRequired(String? reason) => Issues.single(
  const PreconditionRequired('If-Match'),
  at: IssuePath.header / 'if-match',
  hint: reason == null ? null : Because(reason),
);
