/// The key and the arguments of the text of an issue, for a translation file.
library;

import 'issue.dart';
import 'issue_kind.dart';

/// The key of one text of an issue, and the values that the text shows.
///
/// A translation file, for example a file of Slang, has one entry for each key. An entry shows the [args] with
/// placeholders, for example `{limit}`. If an entry counts a value, the value is in the argument `n`, so the file
/// can give one text for each plural form.
///
/// The key of a kind of cadence is in camel case, for example `tooSmallLengthAtLeast`. The key of a [DomainIssue] is
/// its code, for example `shop.sku_taken`, and its [args] are its params.
final class MessageKey {
  /// Makes a key with its arguments.
  const MessageKey(this.key, {this.args = const {}});

  /// The key of the text of the message of [issue].
  factory MessageKey.of(Issue issue) => _keyOf(issue.kind);

  /// The key of the title of a problem with the [status].
  ///
  /// A status with its own title has the key `title` and the status, for example `title404`. Another status has
  /// the key `titleServer` if it is 500 or more, and `titleClient` if not.
  factory MessageKey.title(int status) => .new(
    englishMessageTemplates.containsKey('title$status')
        ? 'title$status'
        : status >= 500
        ? 'titleServer'
        : 'titleClient',
  );

  /// The key of the entry, for example `required` or `shop.sku_taken`.
  final String key;

  /// The values that the text shows, by the name of the placeholder.
  final Map<String, Object> args;

  @override
  bool operator ==(Object other) => other is MessageKey && other.key == key && _sameArgs(other.args, args);

  @override
  int get hashCode => Object.hash(key, Object.hashAllUnordered(args.entries.map((e) => Object.hash(e.key, e.value))));

  @override
  String toString() => args.isEmpty ? key : '$key $args';

  static bool _sameArgs(Map<String, Object> a, Map<String, Object> b) =>
      a.length == b.length && a.entries.every((entry) => b[entry.key] == entry.value);
}

MessageKey _keyOf(IssueKind kind) => switch (kind) {
  Malformed(:final format, offset: null) => _key('malformed', {'format': format}),
  Malformed(:final format, :final offset?) => _key('malformedAtByte', {'format': format, 'offset': offset}),
  FieldNotSelectable(:final path, :final allowed) => _key('fieldNotSelectable', {
    'path': path,
    'allowed': allowed.join(', '),
  }),
  PayloadTooLarge(:final limit) => _key('payloadTooLarge', {'n': limit}),
  RequestTimedOut(:final limit) => _key('requestTimedOut', {'n': limit.inMilliseconds}),
  ResponseTooLarge(:final limit) => _key('responseTooLarge', {'n': limit}),
  UnsupportedMediaType(received: null) => const .new('mediaTypeRequired'),
  UnsupportedMediaType(:final received?) => _key('unsupportedMediaType', {'received': received}),
  NotAcceptable() => const .new('notAcceptable'),
  UpgradeRequired() => const .new('upgradeRequired'),
  NotImplemented(:final method) => _key('notImplemented', {'method': method}),
  MethodNotAllowed(:final method, :final allowed) => _key('methodNotAllowed', {
    'method': method,
    'allowed': allowed.join(', '),
  }),
  AuthenticationRequired() => const .new('authenticationRequired'),
  AuthenticationInvalid() => const .new('authenticationInvalid'),
  InsufficientUserAuthentication(:final maxAge) => _key('insufficientUserAuthentication', {'n': maxAge.inSeconds}),
  IdentityUnresolvable() => const .new('identityUnresolvable'),
  InsufficientScope(:final required) => _key('insufficientScope', {'required': required.join(', ')}),
  Forbidden(permission: null) => const .new('forbidden'),
  Forbidden(:final permission?) => _key('forbiddenPermission', {'permission': permission}),
  PaymentRequired(plan: null) => const .new('paymentRequired'),
  PaymentRequired(:final plan?) => _key('paymentRequiredPlan', {'plan': plan}),
  CrossSiteRequest() => const .new('crossSiteRequest'),
  RateLimited(:final retryAfter) => _key('rateLimited', {'n': wholeSeconds(retryAfter)}),
  QuotaExceeded(:final policy, :final resetsAt) => _key('quotaExceeded', {
    'policy': policy,
    'resetsAt': resetsAt.toUtc().toIso8601String(),
  }),
  Required() => const .new('required'),
  UnknownField() => const .new('unknownField'),
  TypeMismatch(:final expected) => .new('typeMismatch${_upperFirst(expected.name)}'),
  NullNotAllowed() => const .new('nullNotAllowed'),
  TooSmall(:final bound) => _boundKey('tooSmall', bound, bound.inclusive ? 'AtLeast' : 'MoreThan'),
  TooLarge(:final bound) => _boundKey('tooLarge', bound, bound.inclusive ? 'AtMost' : 'LessThan'),
  NotMultipleOf(:final step) => _key('notMultipleOf', {'step': _number(step)}),
  InvalidFormat(:final format) when format.isPattern => _key('invalidFormatPattern', {
    'name': format.name.replaceAll('_', ' '),
    'aName': _withArticle(format.name.replaceAll('_', ' ')),
  }),
  InvalidFormat(:final format) when _formats.contains(format.name) => .new(
    'invalidFormat${_camel(format.name)}',
  ),
  InvalidFormat(:final format) => _key('invalidFormat', {'name': format.name}),
  NotOneOf(:final allowed) => _key('notOneOf', {'allowed': allowed.join(', ')}),
  NoVariantMatched() => const .new('noVariantMatched'),
  DuplicateItem(:final index, by: null) => _key('duplicateItem', {'index': index}),
  DuplicateItem(:final index, :final by?) => _key('duplicateItemBy', {'index': index, 'by': by}),
  Inconsistent(:final fields, :final rule) => _key('inconsistent', {'fields': fields.join(', '), 'rule': rule}),
  FileTypeNotAllowed(:final received, :final allowed) => _key('fileTypeNotAllowed', {
    'received': received,
    'allowed': allowed.join(', '),
  }),
  FileTypeMismatch(:final declared, :final sniffed) => _key('fileTypeMismatch', {
    'declared': declared,
    'sniffed': sniffed,
  }),
  InvalidImage() => const .new('invalidImage'),
  TooDeep(:final limit) => _key('tooDeep', {'n': limit}),
  InvalidCursor() => const .new('invalidCursor'),
  CursorMismatch(:final part) => _key('cursorMismatch', {'part': part}),
  CursorExpired() => const .new('cursorExpired'),
  TooManyIssues(:final limit) => _key('tooManyIssues', {'n': limit}),
  NotFound(:final resource) => _key('notFound', {'resource': resource}),
  Gone(:final resource) => _key('gone', {'resource': resource}),
  Conflict(reason: null) => const .new('conflict'),
  Conflict(:final reason?) => _key('conflictReason', {'reason': reason}),
  PreconditionRequired(:final header) => _key('preconditionRequired', {'header': header}),
  PreconditionFailed(:final header) => _key('preconditionFailed', {'header': header}),
  IdempotencyInProgress() => const .new('idempotencyInProgress'),
  IdempotencyKeyReused() => const .new('idempotencyKeyReused'),
  UpstreamFailed(:final service) => _key('upstreamFailed', {'service': service}),
  UpstreamTimedOut(:final service) => _key('upstreamTimedOut', {'service': service}),
  UpstreamUnavailable(:final service) => _key('upstreamUnavailable', {'service': service}),
  DeadlineExceeded() => const .new('deadlineExceeded'),
  Unavailable() => const .new('unavailable'),
  VersionRequired(:final sources) => _key('versionRequired', {'sources': sources.join(' or ')}),
  UnsupportedVersion(:final requested, :final supported) => _key('unsupportedVersion', {
    'requested': '$requested',
    'supported': supported.join(', '),
  }),
  VersionConflict(:final values) => _key('versionConflict', {'sources': values.keys.join(' and ')}),
  VersionRetired(:final version, :final sunset) => _key('versionRetired', {
    'version': '$version',
    'sunset': sunset.toUtc().toIso8601String().substring(0, 10),
  }),
  Unexpected() ||
  ContractViolation() ||
  WorkClosed() ||
  WorkMismatch() ||
  UnregisteredEffect() ||
  NoSample() ||
  Internal() => const .new('internal'),
  DomainIssue(:final code, :final params) => _key(code, {
    for (final MapEntry(:key, :value) in params.entries) key: ?value,
  }),
};

/// Makes the key [key] with the arguments [args].
MessageKey _key(String key, Map<String, Object> args) => .new(key, args: args);

MessageKey _boundKey(String prefix, Bound bound, String comparison) {
  final key = '$prefix${_upperFirst(bound.measure.name)}$comparison';
  return switch (bound.measure) {
    .value => _key(key, {'limit': _number(bound.limit)}),
    .length || .bytes || .pixels || .items || .scale => _key(key, {'n': _whole(bound.limit)}),
  };
}

const _formats = {'email', 'uuid', 'uri', 'timestamp', 'date', 'decimal', 'base64url', 'api_version'};

String _upperFirst(String text) => text.isEmpty ? text : '${text[0].toUpperCase()}${text.substring(1)}';

String _camel(String name) => name.split('_').map(_upperFirst).join();

String _withArticle(String name) =>
    '${'aeiou'.contains(name.isEmpty ? 'x' : name[0].toLowerCase()) ? 'an' : 'a'} $name';

/// Gives a whole [value] as an `int` if it is in the exact range of a `double` (±2^53). Thus a large limit is not
/// clamped to the range of an `int`.
num _whole(num value) =>
    value is double && value == value.truncateToDouble() && value.abs() <= 9007199254740992 ? value.toInt() : value;

String _number(num value) => '${_whole(value)}';

/// The English text of each key of [MessageKey], in the form of a Slang file.
///
/// A value is a text with placeholders, for example `{limit}`. If an entry counts a value, the value is a map from
/// the plural form (`one` or `other`) to the text. The count is the placeholder `{n}`. The text is the same as
/// the text of `EnglishIssueMessages`. A [DomainIssue] has no entry here, because its key comes from the app.
const Map<String, Object> englishMessageTemplates = {
  'malformed': 'The {format} is not well formed',
  'malformedAtByte': 'The {format} is not well formed at byte {offset}',
  'fieldNotSelectable': 'The field {path} cannot be selected. Select some of: {allowed}',
  'payloadTooLarge': {'one': 'Must be at most {n} byte', 'other': 'Must be at most {n} bytes'},
  'requestTimedOut': {
    'one': 'The body stopped for more than {n} millisecond. Send the body without a long pause',
    'other': 'The body stopped for more than {n} milliseconds. Send the body without a long pause',
  },
  'responseTooLarge': {'one': 'The response is larger than {n} byte', 'other': 'The response is larger than {n} bytes'},
  'mediaTypeRequired': 'A media type is required',
  'unsupportedMediaType': 'The media type {received} is not supported',
  'notAcceptable': 'No media type in the Accept header is available',
  'upgradeRequired': 'The endpoint is a WebSocket. Send the request with the header Upgrade: websocket',
  'notImplemented': 'The method {method} is not implemented',
  'methodNotAllowed': 'The method {method} is not allowed. Use {allowed}',
  'authenticationRequired': 'Authentication is required',
  'authenticationInvalid': 'The credentials are not valid',
  'insufficientUserAuthentication': {
    'one': 'Authenticate again. The authentication must be at most {n} second old',
    'other': 'Authenticate again. The authentication must be at most {n} seconds old',
  },
  'identityUnresolvable': 'The identity cannot be resolved',
  'insufficientScope': 'Requires the scope {required}',
  'forbidden': 'You do not have permission',
  'forbiddenPermission': 'Requires the permission {permission}',
  'paymentRequired': 'A payment is required',
  'paymentRequiredPlan': 'Requires the {plan} plan',
  'crossSiteRequest': 'A page of another site cannot send this request',
  'rateLimited': {
    'one': 'Too many requests. Try again in {n} second',
    'other': 'Too many requests. Try again in {n} seconds',
  },
  'quotaExceeded': 'The quota {policy} is used. It starts again at {resetsAt}',
  'required': 'Required',
  'unknownField': 'Unknown field',
  'typeMismatchString': 'Must be a string',
  'typeMismatchInteger': 'Must be an integer',
  'typeMismatchNumber': 'Must be a number',
  'typeMismatchBoolean': 'Must be a boolean',
  'typeMismatchObject': 'Must be an object',
  'typeMismatchArray': 'Must be an array',
  'typeMismatchBytes': 'Must be bytes',
  'typeMismatchNullValue': 'Must be null',
  'nullNotAllowed': 'Must not be null',
  'tooSmallValueAtLeast': 'Must be at least {limit}',
  'tooSmallLengthAtLeast': {'one': 'Must be at least {n} character', 'other': 'Must be at least {n} characters'},
  'tooSmallBytesAtLeast': {'one': 'Must be at least {n} byte', 'other': 'Must be at least {n} bytes'},
  'tooSmallPixelsAtLeast': {'one': 'Must be at least {n} pixel', 'other': 'Must be at least {n} pixels'},
  'tooSmallItemsAtLeast': {'one': 'Must have at least {n} item', 'other': 'Must have at least {n} items'},
  'tooSmallScaleAtLeast': {
    'one': 'Must have at least {n} decimal place',
    'other': 'Must have at least {n} decimal places',
  },
  'tooSmallValueMoreThan': 'Must be more than {limit}',
  'tooSmallLengthMoreThan': {'one': 'Must be more than {n} character', 'other': 'Must be more than {n} characters'},
  'tooSmallBytesMoreThan': {'one': 'Must be more than {n} byte', 'other': 'Must be more than {n} bytes'},
  'tooSmallPixelsMoreThan': {'one': 'Must be more than {n} pixel', 'other': 'Must be more than {n} pixels'},
  'tooSmallItemsMoreThan': {'one': 'Must have more than {n} item', 'other': 'Must have more than {n} items'},
  'tooSmallScaleMoreThan': {
    'one': 'Must have more than {n} decimal place',
    'other': 'Must have more than {n} decimal places',
  },
  'tooLargeValueAtMost': 'Must be at most {limit}',
  'tooLargeLengthAtMost': {'one': 'Must be at most {n} character', 'other': 'Must be at most {n} characters'},
  'tooLargeBytesAtMost': {'one': 'Must be at most {n} byte', 'other': 'Must be at most {n} bytes'},
  'tooLargePixelsAtMost': {'one': 'Must be at most {n} pixel', 'other': 'Must be at most {n} pixels'},
  'tooLargeItemsAtMost': {'one': 'Must have at most {n} item', 'other': 'Must have at most {n} items'},
  'tooLargeScaleAtMost': {
    'one': 'Must have at most {n} decimal place',
    'other': 'Must have at most {n} decimal places',
  },
  'tooLargeValueLessThan': 'Must be less than {limit}',
  'tooLargeLengthLessThan': {'one': 'Must be less than {n} character', 'other': 'Must be less than {n} characters'},
  'tooLargeBytesLessThan': {'one': 'Must be less than {n} byte', 'other': 'Must be less than {n} bytes'},
  'tooLargePixelsLessThan': {'one': 'Must be less than {n} pixel', 'other': 'Must be less than {n} pixels'},
  'tooLargeItemsLessThan': {'one': 'Must have less than {n} item', 'other': 'Must have less than {n} items'},
  'tooLargeScaleLessThan': {
    'one': 'Must have less than {n} decimal place',
    'other': 'Must have less than {n} decimal places',
  },
  'notMultipleOf': 'Must be a multiple of {step}',
  'invalidFormatPattern': 'Must be {aName}',
  'invalidFormatEmail': 'Must be an email address',
  'invalidFormatUuid': 'Must be a UUID',
  'invalidFormatUri': 'Must be an absolute URI',
  'invalidFormatTimestamp': 'Must be an RFC 3339 timestamp',
  'invalidFormatDate': 'Must be a date in the form YYYY-MM-DD',
  'invalidFormatDecimal': 'Must be a decimal number',
  'invalidFormatBase64url': 'Must be base64url text',
  'invalidFormatApiVersion': 'Must be an API version',
  'invalidFormat': 'Must be a {name}',
  'notOneOf': 'Must be one of: {allowed}',
  'noVariantMatched': 'Does not match any variant',
  'duplicateItem': 'Duplicates item {index}',
  'duplicateItemBy': 'Duplicates the {by} of item {index}',
  'inconsistent': 'The fields {fields} break the rule {rule}',
  'fileTypeNotAllowed': 'The file type {received} is not allowed. Use {allowed}',
  'fileTypeMismatch': 'The file is {sniffed}, not {declared}',
  'invalidImage': 'The image cannot be read',
  'tooDeep': {'one': 'Must be nested at most {n} level', 'other': 'Must be nested at most {n} levels'},
  'invalidCursor': 'The cursor is not valid. Start again from the first page',
  'cursorMismatch': 'The cursor is for a different {part}',
  'cursorExpired': 'The cursor expired. Start again from the first page',
  'tooManyIssues': {
    'one': 'There are more than {n} issue. Only the first are shown',
    'other': 'There are more than {n} issues. Only the first are shown',
  },
  'notFound': 'The {resource} does not exist',
  'gone': 'The {resource} no longer exists',
  'conflict': 'Conflicts with the current state',
  'conflictReason': '{reason}',
  'preconditionRequired': 'The {header} header is required',
  'preconditionFailed': 'The {header} condition failed',
  'idempotencyInProgress': 'A request with this idempotency key is in progress',
  'idempotencyKeyReused': 'The idempotency key was used for a different request',
  'upstreamFailed': 'The upstream service {service} failed',
  'upstreamTimedOut': 'The upstream service {service} did not respond in time',
  'upstreamUnavailable': 'The upstream service {service} is unavailable',
  'deadlineExceeded': 'The request took too long',
  'unavailable': 'The service is unavailable',
  'versionRequired': 'An API version is required. Give it in {sources}',
  'unsupportedVersion': 'The API version {requested} is not supported. Use {supported}',
  'versionConflict': 'The API versions in {sources} do not agree',
  'versionRetired': 'The API version {version} was retired on {sunset}',
  'internal': 'An internal error occurred',
  'title400': 'The request is invalid',
  'title401': 'Authentication is required',
  'title402': 'A payment is required',
  'title403': 'The request is forbidden',
  'title404': 'The resource was not found',
  'title405': 'The method is not allowed',
  'title406': 'No acceptable media type is available',
  'title409': 'The request conflicts with the current state',
  'title410': 'The resource is gone',
  'title412': 'A precondition failed',
  'title413': 'The content is too large',
  'title415': 'The media type is not supported',
  'title422': 'The request cannot be processed',
  'title428': 'A precondition is required',
  'title429': 'Too many requests',
  'title500': 'An internal error occurred',
  'title501': 'The method is not implemented',
  'title502': 'An upstream service failed',
  'title503': 'The service is unavailable',
  'title504': 'An upstream service timed out',
  'titleServer': 'The server failed',
  'titleClient': 'The request failed',
};
