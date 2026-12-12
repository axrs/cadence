/// The text that a person reads for an issue and for a problem.
library;

import 'issue.dart';
import 'issue_kind.dart';

/// Gives the message of an issue and the title of a problem.
///
/// The edge renders a message from the code and the params of an issue. An issue does not keep a message. Each
/// language has its own instance. Do not use the text of a message in a program: use the code and the params.
abstract interface class IssueMessages {
  /// Returns the message for [issue], for example `Must be at least 1 character`.
  String message(Issue issue);

  /// Returns the title of a problem with the [status], for example `The request is invalid`.
  String title(int status);
}

/// The English messages. This is the default.
///
/// To give a message for a `DomainIssue`, extend this class and override [message]. Call `super.message` for the
/// other kinds. Without an override, a `DomainIssue` gets the title of its status as its message.
base class EnglishIssueMessages implements IssueMessages {
  /// Makes the English messages.
  const EnglishIssueMessages();

  @override
  String message(Issue issue) => switch (issue.kind) {
    Malformed(:final format, :final offset) =>
      'The $format is not well formed${offset == null ? '' : ' at byte $offset'}',
    FieldNotSelectable(:final path, :final allowed) =>
      'The field $path cannot be selected. Select some of: ${allowed.join(', ')}',
    PayloadTooLarge(:final limit) => 'Must be at most ${_count(limit, 'byte')}',
    RequestTimedOut(:final limit) =>
      'The body stopped for more than ${_count(limit.inMilliseconds, 'millisecond')}. Send the body without a long pause',
    ResponseTooLarge(:final limit) => 'The response is larger than ${_count(limit, 'byte')}',
    UnsupportedMediaType(received: null) => 'A media type is required',
    UnsupportedMediaType(:final received?) => 'The media type $received is not supported',
    NotAcceptable() => 'No media type in the Accept header is available',
    UpgradeRequired() => 'The endpoint is a WebSocket. Send the request with the header Upgrade: websocket',
    NotImplemented(:final method) => 'The method $method is not implemented',
    MethodNotAllowed(:final method, :final allowed) => 'The method $method is not allowed. Use ${allowed.join(', ')}',
    AuthenticationRequired() => 'Authentication is required',
    AuthenticationInvalid() => 'The credentials are not valid',
    InsufficientUserAuthentication(:final maxAge) =>
      'Authenticate again. The authentication must be at most ${_count(maxAge.inSeconds, 'second')} old',
    IdentityUnresolvable() => 'The identity cannot be resolved',
    InsufficientScope(:final required) => 'Requires the scope ${required.join(', ')}',
    Forbidden(permission: null) => 'You do not have permission',
    Forbidden(:final permission?) => 'Requires the permission $permission',
    PaymentRequired(:final plan) => plan == null ? 'A payment is required' : 'Requires the $plan plan',
    CrossSiteRequest() => 'A page of another site cannot send this request',
    RateLimited(:final retryAfter) => 'Too many requests. Try again in ${_count(wholeSeconds(retryAfter), 'second')}',
    QuotaExceeded(:final policy, :final resetsAt) =>
      'The quota $policy is used. It starts again at ${resetsAt.toUtc().toIso8601String()}',
    Required() => 'Required',
    UnknownField() => 'Unknown field',
    TypeMismatch(:final expected) => 'Must be ${_typeNames[expected] ?? expected.name}',
    NullNotAllowed() => 'Must not be null',
    TooSmall(:final bound) => _bound(bound, bound.inclusive ? 'at least' : 'more than'),
    TooLarge(:final bound) => _bound(bound, bound.inclusive ? 'at most' : 'less than'),
    NotMultipleOf(:final step) => 'Must be a multiple of ${_number(step)}',
    InvalidFormat(:final format) => 'Must be ${_formatName(format)}',
    NotOneOf(:final allowed) => 'Must be one of: ${allowed.join(', ')}',
    NoVariantMatched() => 'Does not match any variant',
    DuplicateItem(:final index, by: null) => 'Duplicates item $index',
    DuplicateItem(:final index, :final by?) => 'Duplicates the $by of item $index',
    Inconsistent(:final fields, :final rule) => 'The fields ${fields.join(', ')} break the rule $rule',
    FileTypeNotAllowed(:final received, :final allowed) =>
      'The file type $received is not allowed. Use ${allowed.join(', ')}',
    FileTypeMismatch(:final declared, :final sniffed) => 'The file is $sniffed, not $declared',
    InvalidImage() => 'The image cannot be read',
    TooDeep(:final limit) => 'Must be nested at most ${_count(limit, 'level')}',
    InvalidCursor() => 'The cursor is not valid. Start again from the first page',
    CursorMismatch(:final part) => 'The cursor is for a different $part',
    CursorExpired() => 'The cursor expired. Start again from the first page',
    TooManyIssues(:final limit) => 'There are more than ${_count(limit, 'issue')}. Only the first are shown',
    NotFound(:final resource) => 'The $resource does not exist',
    Gone(:final resource) => 'The $resource no longer exists',
    Conflict(reason: null) => 'Conflicts with the current state',
    Conflict(:final reason?) => reason,
    PreconditionRequired(:final header) => 'The $header header is required',
    PreconditionFailed(:final header) => 'The $header condition failed',
    IdempotencyInProgress() => 'A request with this idempotency key is in progress',
    IdempotencyKeyReused() => 'The idempotency key was used for a different request',
    UpstreamFailed(:final service) => 'The upstream service $service failed',
    UpstreamTimedOut(:final service) => 'The upstream service $service did not respond in time',
    UpstreamUnavailable(:final service) => 'The upstream service $service is unavailable',
    DeadlineExceeded() => 'The request took too long',
    Unavailable() => 'The service is unavailable',
    VersionRequired(:final sources) => 'An API version is required. Give it in ${sources.join(' or ')}',
    UnsupportedVersion(:final requested, :final supported) =>
      'The API version $requested is not supported. Use ${supported.join(', ')}',
    VersionConflict(:final values) => 'The API versions in ${values.keys.join(' and ')} do not agree',
    VersionRetired(:final version, :final sunset) =>
      'The API version $version was retired on ${sunset.toUtc().toIso8601String().substring(0, 10)}',
    Unexpected() ||
    ContractViolation() ||
    WorkClosed() ||
    WorkMismatch() ||
    UnregisteredEffect() ||
    NoSample() ||
    Internal() => 'An internal error occurred',
    DomainIssue() => title(issue.status),
  };

  @override
  String title(int status) =>
      _titles[status] ??
      switch (status) {
        >= 500 => 'The server failed',
        _ => 'The request failed',
      };

  static const _titles = {
    400: 'The request is invalid',
    401: 'Authentication is required',
    402: 'A payment is required',
    403: 'The request is forbidden',
    404: 'The resource was not found',
    405: 'The method is not allowed',
    406: 'No acceptable media type is available',
    409: 'The request conflicts with the current state',
    410: 'The resource is gone',
    412: 'A precondition failed',
    413: 'The content is too large',
    415: 'The media type is not supported',
    422: 'The request cannot be processed',
    428: 'A precondition is required',
    429: 'Too many requests',
    500: 'An internal error occurred',
    501: 'The method is not implemented',
    502: 'An upstream service failed',
    503: 'The service is unavailable',
    504: 'An upstream service timed out',
  };

  static const _typeNames = {
    DataType.string: 'a string',
    DataType.integer: 'an integer',
    DataType.number: 'a number',
    DataType.boolean: 'a boolean',
    DataType.object: 'an object',
    DataType.array: 'an array',
    DataType.bytes: 'bytes',
    DataType.nullValue: 'null',
  };

  static String _bound(Bound bound, String comparison) {
    final limit = bound.limit;
    return switch (bound.measure) {
      .value => 'Must be $comparison ${_number(limit)}',
      .length => 'Must be $comparison ${_count(limit, 'character')}',
      .bytes => 'Must be $comparison ${_count(limit, 'byte')}',
      .pixels => 'Must be $comparison ${_count(limit, 'pixel')}',
      .items => 'Must have $comparison ${_count(limit, 'item')}',
      .scale => 'Must have $comparison ${_count(limit, 'decimal place')}',
    };
  }

  static String _formatName(Format format) {
    if (format.isPattern) {
      final name = format.name.replaceAll('_', ' ');
      return '${'aeiou'.contains(name.isEmpty ? 'x' : name[0].toLowerCase()) ? 'an' : 'a'} $name';
    }
    return switch (format) {
      .email => 'an email address',
      .uuid => 'a UUID',
      .uri => 'an absolute URI',
      .timestamp => 'an RFC 3339 timestamp',
      .date => 'a date in the form YYYY-MM-DD',
      .decimal => 'a decimal number',
      .base64url => 'base64url text',
      .apiVersion => 'an API version',
      _ => 'a ${format.name}',
    };
  }

  static String _count(num count, String unit) => '${_number(count)} $unit${count == 1 ? '' : 's'}';

  static String _number(num value) => value is double && value == value.truncateToDouble() && value.isFinite
      ? value.toInt().toString()
      : value.toString();
}
