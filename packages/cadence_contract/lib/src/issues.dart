/// The collection of the issues of a failed operation.
library;

import 'issue.dart';
import 'issue_kind.dart';
import 'issue_path.dart';
import 'problem.dart';

/// The issues of a failed operation. There is always one issue or more.
///
/// The order of the issues does not change. Each operation returns a new collection.
final class Issues extends Iterable<Issue> {
  /// Makes a collection with [first] and the issues in [rest].
  Issues.of(Issue first, {Iterable<Issue> rest = const []}) : _items = List.unmodifiable([first, ...rest]);

  /// Makes a collection with one issue of the kind [kind].
  ///
  /// The arguments have the same meaning as in [Issue.new].
  factory Issues.single(IssueKind kind, {IssueSource? source, IssuePath at = .root, Hint? hint}) =>
      Issues.of(Issue(kind, source: source, at: at, hint: hint));

  Issues._(this._items);

  /// Makes a collection with the issues in [issues].
  ///
  /// If [issues] is empty, returns `null`. Use this method if the list can be empty. [Issues.of] needs a first issue.
  static Issues? tryOf(Iterable<Issue> issues) {
    final items = List<Issue>.unmodifiable(issues);
    return items.isEmpty ? null : Issues._(items);
  }

  final List<Issue> _items;

  @override
  Iterator<Issue> get iterator => _items.iterator;

  @override
  int get length => _items.length;

  @override
  Issue get first => _items.first;

  /// Returns a new collection with these issues and then the issues in [other].
  Issues operator +(Issues other) => ._(List.unmodifiable([..._items, ...other]));

  /// Returns a new collection in which each issue has the source [source]. See [Issue.under].
  Issues under(IssueSource source) => _map((issue) => issue.under(source));

  /// Returns a new collection in which each path starts with [segment]. See [Issue.prefixed].
  Issues prefixed(PathSegment segment) => _map((issue) => issue.prefixed(segment));

  /// Returns a new collection in which each issue is at the path [at]. See [Issue.rehome].
  Issues rehome(IssuePath at) => _map((issue) => issue.rehome(at));

  /// Returns a new collection in which no issue keeps its received value. See [Issue.redacted].
  Issues redacted() => _map((issue) => issue.redacted());

  /// Returns a new collection in which each issue is about the key of a map. See [Issue.keyed].
  Issues keyed() => _map((issue) => issue.keyed());

  /// The issues with the severity [Severity.error].
  Iterable<Issue> get errors => _items.where((issue) => issue.severity == .error);

  /// The issues with the severity [Severity.deprecation].
  Iterable<Issue> get deprecations => _items.where((issue) => issue.severity == .deprecation);

  /// The issues for each source, in the order of the first issue of each source.
  ///
  /// The map and its lists cannot be changed.
  Map<IssueSource, List<Issue>> get bySource {
    final groups = <IssueSource, List<Issue>>{};
    for (final issue in _items) {
      (groups[issue.source] ??= []).add(issue);
    }
    return Map.unmodifiable({
      for (final MapEntry(:key, :value) in groups.entries) key: List<Issue>.unmodifiable(value),
    });
  }

  /// The issues with the JSON Pointer [pointer], for example `/body/sku`.
  Iterable<Issue> at(String pointer) => _items.where((issue) => issue.pointer == pointer);

  /// The HTTP status of a response with these issues.
  ///
  /// The issue of the earliest node of the decision diagram decides the status. See [statusWith].
  int get status => statusWith();

  /// Returns the HTTP status of a response with these issues.
  ///
  /// The rules are:
  ///
  /// 1. If an issue is [Visibility.internal], the status is 500. If all internal issues come from an upstream
  ///    system, the status is 502.
  /// 2. Only the issues with [Severity.error] decide. If there is no error, all issues decide.
  /// 3. The issue of the earliest node of the decision diagram wins. If two issues have the same node, the first
  ///    issue wins.
  ///
  /// The input validation kinds give [validationStatus]. The default is 422: the request was well formed, but its
  /// values failed validation. A request that cannot be read, for example `Malformed`, gives 400.
  int statusWith({int validationStatus = 422}) {
    final internal = _items.where((issue) => issue.visibility == .internal).toList();
    if (internal.isNotEmpty) {
      return internal.every((issue) => issue.status == 502) ? 502 : 500;
    }
    final deciding = errors.isEmpty ? _items : errors.toList();
    var winner = deciding.first;
    for (final issue in deciding.skip(1)) {
      if (_node(issue.kind).index < _node(winner.kind).index) winner = issue;
    }
    return _isValidation(winner.kind) ? validationStatus : winner.status;
  }

  /// These issues as the client can see them.
  ///
  /// If there is an internal issue, returns one issue of the kind [Internal] and nothing more. Otherwise returns
  /// these issues.
  Issues get public => _items.any((issue) => issue.visibility == .internal) ? .single(const Internal()) : this;

  /// The code of the first issue that the client can see. See [public].
  String get publicCode => public.first.kind.descriptor.code;

  /// The stage of the decision diagram that gives [kind]. An earlier stage wins.
  ///
  /// The order has these steps:
  ///
  /// 1. `503`, `501`, `405` and `429`.
  /// 2. The version kinds (`400` and `410`).
  /// 3. `401`, then `403` for the identity and the scopes.
  /// 4. `408` and `413`, `415`, `400` and `422`, `428`.
  /// 5. `403` and `404` for the tenant.
  /// 6. `402`, `406`, the idempotency kinds, `410`, `412`, `409`.
  /// 7. `502` and `504`.
  static _Stage _node(IssueKind kind) => switch (kind) {
    Unavailable() => .unavailable,
    NotImplemented() || MethodNotAllowed() || RateLimited() || QuotaExceeded() || UpgradeRequired() => .routing,
    VersionRequired() || UnsupportedVersion() || VersionConflict() || VersionRetired() => .version,
    CrossSiteRequest() || AuthenticationRequired() => .authentication,
    AuthenticationInvalid() || InsufficientUserAuthentication() => .authentication,
    IdentityUnresolvable() || InsufficientScope() => .identity,
    PayloadTooLarge() || ResponseTooLarge() || RequestTimedOut() => .size,
    UnsupportedMediaType() => .mediaType,
    _ when kind is Malformed || kind is FieldNotSelectable || _isValidation(kind) => .validation,
    PreconditionRequired() => .preconditionRequired,
    Forbidden() || NotFound() => .tenant,
    PaymentRequired() => .payment,
    NotAcceptable() => .acceptable,
    IdempotencyInProgress() || IdempotencyKeyReused() => .idempotency,
    Gone() => .gone,
    PreconditionFailed() => .preconditionFailed,
    Conflict() => .conflict,
    UpstreamFailed() || UpstreamTimedOut() || UpstreamUnavailable() || DeadlineExceeded() => .upstream,
    DomainIssue(:final status) => _nodeOfStatus(status),
    // An issue has many kinds, and an app adds its own. The other kinds share one answer.
    // ignore: avoid-wildcard-cases-with-sealed-classes
    _ => .other,
  };

  /// The stage of a kind of an app, from its [status].
  static _Stage _nodeOfStatus(int status) => switch (status) {
    503 => .unavailable,
    501 || 405 => .routing,
    401 => .authentication,
    408 || 413 => .size,
    415 => .mediaType,
    400 || 422 => .validation,
    428 => .preconditionRequired,
    403 || 404 => .tenant,
    402 => .payment,
    406 => .acceptable,
    410 => .gone,
    412 => .preconditionFailed,
    409 => .conflict,
    502 || 504 => .upstream,
    _ => .appStatus,
  };

  static bool _isValidation(IssueKind kind) => switch (kind) {
    InvalidCursor() ||
    CursorMismatch() ||
    CursorExpired() ||
    Required() ||
    UnknownField() ||
    TypeMismatch() ||
    NullNotAllowed() ||
    TooSmall() ||
    TooLarge() ||
    NotMultipleOf() ||
    InvalidFormat() ||
    NotOneOf() ||
    NoVariantMatched() ||
    DuplicateItem() ||
    Inconsistent() ||
    FileTypeNotAllowed() ||
    FileTypeMismatch() ||
    InvalidImage() => true,
    // An issue has many kinds, and an app adds its own. The other kinds share one answer.
    // ignore: avoid-wildcard-cases-with-sealed-classes
    _ => false,
  };

  Issues _map(Issue Function(Issue issue) f) => ._(List.unmodifiable(_items.map(f)));

  /// Gives one line for each issue, with [Issue.describe], in the [namespace]. Each line starts with [prefix].
  ///
  /// ```text
  /// - cadence.duplicate_item at /routes/GetNote: the route GET /notes/{noteId} has the same name
  /// - warning: cadence.inconsistent at /settings/work: give a work, or UnitOfWork.none
  /// ```
  String describe({String namespace = Problem.defaultNamespace, String prefix = '- '}) => [
    for (final issue in _items) '$prefix${issue.describe(namespace: namespace)}',
  ].join('\n');

  @override
  String toString() => 'Issues(${_items.map((i) => i.describe()).join('; ')})';
}

/// The stages of the decision diagram that give an issue, in the order of the diagram. An earlier stage wins.
enum _Stage {
  /// `503`: the service is not available.
  unavailable,

  /// `501`, `405` and `429`: the route, the method and the rate limits.
  routing,

  /// The version kinds (`400` and `410`).
  version,

  /// `401`, and a cross-site write.
  authentication,

  /// `403` for the identity and the scopes.
  identity,

  /// `408` and `413`: the time and the size of the request.
  size,

  /// `415`: the media type of the body.
  mediaType,

  /// `400` and `422`: the request cannot be read, or its values are not valid.
  validation,

  /// `428`: the request needs a precondition.
  preconditionRequired,

  /// `403` and `404` for the tenant and the resource.
  tenant,

  /// `402`: the request needs a payment.
  payment,

  /// `406`: no representation is acceptable.
  acceptable,

  /// The idempotency kinds.
  idempotency,

  /// `410`: the resource is gone.
  gone,

  /// `412`: a precondition failed.
  preconditionFailed,

  /// `409`: the request conflicts with the state of the resource.
  conflict,

  /// Another status of a kind of an app.
  appStatus,

  /// `502` and `504`: another system failed.
  upstream,

  /// Each other kind.
  other,
}
