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
      if (_node(issue.kind) < _node(winner.kind)) winner = issue;
    }
    return _isValidation(winner.kind) ? validationStatus : winner.status;
  }

  /// These issues as the client can see them.
  ///
  /// If there is an internal issue, returns one issue of the kind [Internal] and nothing more. Otherwise returns
  /// these issues.
  Issues get public => _items.any((issue) => issue.visibility == .internal) ? .single(const Internal()) : this;

  /// The position of the node of the decision diagram that gives [kind]. A lower node is earlier.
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
  static int _node(IssueKind kind) => switch (kind) {
    Unavailable() => 0,
    NotImplemented() || MethodNotAllowed() || RateLimited() || QuotaExceeded() => 1,
    VersionRequired() || UnsupportedVersion() || VersionConflict() || VersionRetired() => 2,
    CrossSiteRequest() || AuthenticationRequired() || AuthenticationInvalid() || InsufficientUserAuthentication() => 3,
    IdentityUnresolvable() || InsufficientScope() => 4,
    PayloadTooLarge() || ResponseTooLarge() || RequestTimedOut() => 5,
    UnsupportedMediaType() => 6,
    Malformed() || FieldNotSelectable() => 7,
    _ when _isValidation(kind) => 7,
    PreconditionRequired() => 8,
    Forbidden() || NotFound() => 9,
    PaymentRequired() => 10,
    NotAcceptable() => 11,
    IdempotencyInProgress() || IdempotencyKeyReused() => 12,
    Gone() => 14,
    PreconditionFailed() => 15,
    Conflict() => 16,
    UpstreamFailed() || UpstreamTimedOut() || UpstreamUnavailable() || DeadlineExceeded() => 18,
    DomainIssue(:final status) => _nodeOfStatus(status),
    // An issue has many kinds, and an app adds its own. The other kinds share one answer.
    // ignore: avoid-wildcard-cases-with-sealed-classes
    _ => 19,
  };

  /// The position for a kind of an app, from its [status].
  static int _nodeOfStatus(int status) => switch (status) {
    503 => 0,
    501 || 405 => 1,
    401 => 3,
    408 || 413 => 5,
    415 => 6,
    400 || 422 => 7,
    428 => 8,
    403 || 404 => 9,
    402 => 10,
    406 => 11,
    410 => 14,
    412 => 15,
    409 => 16,
    502 || 504 => 18,
    _ => 17,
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
