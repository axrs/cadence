/// The catalog that changes the codes of a problem back into typed issue kinds.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'endpoint_response.dart';

/// Makes a kind from the params of a problem, or gives `null` if the params are not correct.
typedef KindDecoder = IssueKind? Function(Map<String, Object?> params);

/// Changes the code and the params of each issue in a problem back into a typed kind.
///
/// [IssueCatalog.standard] knows each public kind of cadence. A call also knows the kinds that its endpoint declares,
/// in `Endpoint.issues` and in `ResponseSpec.problem`. Add each other kind with [withDomain], for example a kind that
/// an interceptor of the server gives to many endpoints:
///
/// ```dart
/// final shopIssues = IssueCatalog.standard().withDomain([ClientUpgradeRequired.info]);
/// final client = CadenceClient(api: api, issues: shopIssues);
/// ```
///
/// A kind needs `IssueInfo.fromParams`. The generator writes it for a class with `@IssueCode`.
///
/// A code that the catalog does not know, or params that are not correct for the kind, give an [UnknownIssue].
/// This is not an error: a newer server can add codes.
///
/// If the API has a namespace, give it to [IssueCatalog.standard]. The server then sends `shop.not_found` in
/// place of `cadence.not_found`, and the catalog reads it as `NotFound`.
final class IssueCatalog {
  const IssueCatalog._(this._decoders, this.namespace);

  /// The catalog with no kinds. A call then knows only the kinds that its endpoint declares.
  const IssueCatalog.empty() : _decoders = const {}, namespace = Problem.defaultNamespace;

  /// The catalog with each public kind of cadence, and `cadence.internal`, with the codes in the [namespace] of the
  /// API. The default is `cadence`.
  factory IssueCatalog.standard({String namespace = Problem.defaultNamespace}) => IssueCatalog._(
    Map.unmodifiable({
      for (final MapEntry(:key, :value) in _standard.entries) Problem.publicCode(key, namespace: namespace): value,
    }),
    namespace,
  );

  /// The namespace of the API: the codes of the framework start with it, for example `shop.not_found`.
  final String namespace;

  final Map<String, KindDecoder> _decoders;

  /// The codes that the catalog knows.
  Set<String> get codes => _decoders.keys.toSet();

  /// Gives a catalog with the kinds of [infos] too.
  ///
  /// Each info must have a `fromParams` function. An info without it adds nothing, so its code gives an
  /// [UnknownIssue]. If a code is in this catalog already, the info replaces it. A code that starts with `cadence.`
  /// gets the [namespace] of the catalog.
  IssueCatalog withDomain(List<IssueInfo> infos) => ._(
    Map.unmodifiable({
      ..._decoders,
      for (final info in infos)
        if (info.fromParams case final fromParams?)
          Problem.publicCode(info.code, namespace: namespace): (Map<String, Object?> params) =>
              fromParams(params).valueOrNull,
    }),
    namespace,
  );

  /// Gives a catalog that also has each kind that the [endpoint] declares. The kinds of this catalog come first.
  ///
  /// The kinds are those of `Endpoint.issues` and of each `ResponseSpec.problem`. The client calls this method for each
  /// problem, so a client does not give the kinds of its endpoints again.
  IssueCatalog forEndpoint(Endpoint<Object?> endpoint) {
    final declared = withDomain([
      ...endpoint.issues,
      for (final response in endpoint.responses.values) ...response.issues,
    ]);
    return ._(Map.unmodifiable({...declared._decoders, ..._decoders}), namespace);
  }

  /// Gives the kind of the [code] with the [params], for a response with the [status].
  ///
  /// This method does not throw.
  IssueKind kindOf(String code, Map<String, Object?> params, {required int status}) {
    final decoder = _decoders[code];
    if (decoder != null) {
      try {
        if (decoder(params) case final kind?) return kind;
      } on Object {
        // A decoder that throws is the same as params that are not correct.
      }
    }
    return UnknownIssue(code, params, status: status);
  }

  static String? _text(Object? value) => value is String ? value : null;

  static int? _int(Object? value) => value is int ? value : null;

  static List<String>? _texts(Object? value) =>
      value is List && value.every((item) => item is String) ? List<String>.unmodifiable(value) : null;

  static Duration? _seconds(Object? value) => value is int ? .new(seconds: value) : null;

  static DateTime? _time(Object? value) => value is String ? DateTime.tryParse(value) : null;

  static Bound? _bound(Map<String, Object?> params) {
    // The map of the names gives `null` for an unknown name. `byName` throws.
    // ignore: avoid-enum-values-by-index
    final measure = Measure.values.asNameMap()[params['measure']];
    final limit = params['limit'];
    final inclusive = params['inclusive'];
    if (measure == null || limit is! num || inclusive is! bool) return null;
    return Bound(measure: measure, limit: limit, inclusive: inclusive);
  }

  static Format? _format(Map<String, Object?> params) => switch (params) {
    {'format': 'pattern', 'name': final String name} => .pattern(name),
    {'format': final String name} => _formats[name],
    _ => null,
  };

  static const _formats = {
    'email': Format.email,
    'uuid': Format.uuid,
    'uri': Format.uri,
    'timestamp': Format.timestamp,
    'date': Format.date,
    'decimal': Format.decimal,
  };

  static ApiVersion? _version(Object? value) => value is String
      ? (ApiVersion.parse(.major, value).valueOrNull ?? ApiVersion.parse(.dated, value).valueOrNull)
      : null;

  static Duration? _window(Object? value) => switch (value) {
    final String text when text.startsWith('PT') && text.endsWith('S') => _seconds(
      int.tryParse(text.substring(2, text.length - 1)),
    ),
    _ => null,
  };

  static DataType? _dataType(Object? value) => DataType.values.where((type) => type.wireName == value).firstOrNull;

  static final Map<String, KindDecoder> _standard = {
    // Errors of the HTTP exchange.
    Malformed.info.code: (p) => switch (_text(p['format'])) {
      final format? => Malformed(format, offset: _int(p['offset'])),
      null => null,
    },
    PayloadTooLarge.info.code: (p) => switch (_int(p['limit'])) {
      final limit? => PayloadTooLarge(limit),
      null => null,
    },
    RequestTimedOut.info.code: (p) => switch (_int(p['limitMs'])) {
      final ms? => RequestTimedOut(Duration(milliseconds: ms)),
      null => null,
    },
    FieldNotSelectable.info.code: (p) => switch ((_text(p['path']), _texts(p['allowed']))) {
      (final path?, final allowed?) => FieldNotSelectable(path, allowed),
      _ => null,
    },
    UnsupportedMediaType.info.code: (p) => switch (_texts(p['supported'])) {
      final supported? => UnsupportedMediaType(_text(p['received']), supported),
      null => null,
    },
    NotAcceptable.info.code: (p) => switch ((_text(p['accept']), _texts(p['available']))) {
      (final accept?, final available?) => NotAcceptable(accept, available),
      _ => null,
    },
    NotImplemented.info.code: (p) => switch (_text(p['method'])) {
      final method? => NotImplemented(method),
      null => null,
    },
    MethodNotAllowed.info.code: (p) => switch ((_text(p['method']), _texts(p['allowed']))) {
      (final method?, final allowed?) => MethodNotAllowed(method, allowed),
      _ => null,
    },
    // Access.
    AuthenticationRequired.info.code: (p) => AuthenticationRequired(scheme: _text(p['scheme'])),
    // The reason stays on the server. The client sees no params.
    AuthenticationInvalid.info.code: (p) => const AuthenticationInvalid(''),
    IdentityUnresolvable.info.code: (p) => const IdentityUnresolvable(),
    UpgradeRequired.info.code: (p) => const UpgradeRequired(),
    InsufficientScope.info.code: (p) => switch ((_texts(p['required']), _texts(p['granted']))) {
      (final required?, final granted?) => InsufficientScope(required, granted),
      _ => null,
    },
    Forbidden.info.code: (p) => Forbidden(permission: _text(p['permission']), reason: _text(p['reason'])),
    PaymentRequired.info.code: (p) => PaymentRequired(feature: _text(p['feature']), plan: _text(p['plan'])),
    CrossSiteRequest.info.code: (p) => CrossSiteRequest(site: _text(p['site'])),
    InsufficientUserAuthentication.info.code: (p) => switch (_seconds(p['maxAge'])) {
      final maxAge? => InsufficientUserAuthentication(maxAge),
      null => null,
    },
    RateLimited.info.code: (p) =>
        switch ((_text(p['policy']), _int(p['limit']), _window(p['window']), _seconds(p['retryAfter']))) {
          (final policy?, final limit?, final window?, final retryAfter?) => RateLimited(
            policy: policy,
            limit: limit,
            window: window,
            retryAfter: retryAfter,
          ),
          _ => null,
        },
    QuotaExceeded.info.code: (p) => switch ((_text(p['policy']), _int(p['limit']), _time(p['resetsAt']))) {
      (final policy?, final limit?, final resetsAt?) => QuotaExceeded(policy: policy, limit: limit, resetsAt: resetsAt),
      _ => null,
    },
    // Input.
    Required.info.code: (p) => const Required(),
    UnknownField.info.code: (p) => switch (_text(p['name'])) {
      final name? => UnknownField(name),
      null => null,
    },
    TypeMismatch.info.code: (p) => switch ((_dataType(p['expected']), _dataType(p['received']))) {
      (final expected?, final received?) => TypeMismatch(expected: expected, received: received),
      _ => null,
    },
    NullNotAllowed.info.code: (p) => const NullNotAllowed(),
    TooSmall.info.code: (p) => switch (_bound(p)) {
      final bound? => TooSmall(bound),
      null => null,
    },
    TooLarge.info.code: (p) => switch (_bound(p)) {
      final bound? => TooLarge(bound),
      null => null,
    },
    NotMultipleOf.info.code: (p) => switch (p['step']) {
      final num step => NotMultipleOf(step),
      _ => null,
    },
    InvalidFormat.info.code: (p) => switch (_format(p)) {
      final format? => InvalidFormat(format),
      null => null,
    },
    NotOneOf.info.code: (p) => switch (p['allowed']) {
      final List<Object?> allowed => NotOneOf(List.unmodifiable(allowed)),
      _ => null,
    },
    NoVariantMatched.info.code: (p) => NoVariantMatched(discriminator: _text(p['discriminator'])),
    DuplicateItem.info.code: (p) => switch (_int(p['index'])) {
      final index? => DuplicateItem(index, by: _text(p['by'])),
      null => null,
    },
    Inconsistent.info.code: (p) => switch ((_texts(p['fields']), _text(p['rule']))) {
      (final fields?, final rule?) => Inconsistent(fields, rule),
      _ => null,
    },
    FileTypeNotAllowed.info.code: (p) => switch ((_text(p['received']), _texts(p['allowed']))) {
      (final received?, final allowed?) => FileTypeNotAllowed(received, allowed),
      _ => null,
    },
    FileTypeMismatch.info.code: (p) => switch ((_text(p['declared']), _text(p['sniffed']))) {
      (final declared?, final sniffed?) => FileTypeMismatch(declared: declared, sniffed: sniffed),
      _ => null,
    },
    InvalidImage.info.code: (p) => const InvalidImage(),
    TooDeep.info.code: (p) => switch (_int(p['limit'])) {
      final limit? => TooDeep(limit),
      null => null,
    },
    TooManyIssues.info.code: (p) => switch (_int(p['limit'])) {
      final limit? => TooManyIssues(limit),
      null => null,
    },
    // Paging.
    InvalidCursor.info.code: (p) => const InvalidCursor(),
    CursorMismatch.info.code: (p) => switch (_text(p['part'])) {
      final part? => CursorMismatch(part),
      null => null,
    },
    CursorExpired.info.code: (p) => const CursorExpired(),
    // Resources and the system.
    NotFound.info.code: (p) => switch (_text(p['resource'])) {
      final resource? => NotFound(resource, id: _text(p['id'])),
      null => null,
    },
    Gone.info.code: (p) => switch (_text(p['resource'])) {
      final resource? => Gone(resource, id: _text(p['id'])),
      null => null,
    },
    Conflict.info.code: (p) => Conflict(reason: _text(p['reason'])),
    PreconditionRequired.info.code: (p) => switch (_text(p['header'])) {
      final header? => PreconditionRequired(header),
      null => null,
    },
    PreconditionFailed.info.code: (p) => switch (_text(p['header'])) {
      final header? => PreconditionFailed(header),
      null => null,
    },
    IdempotencyInProgress.info.code: (p) => const IdempotencyInProgress(),
    IdempotencyKeyReused.info.code: (p) => const IdempotencyKeyReused(),
    UpstreamFailed.info.code: (p) => switch (_text(p['service'])) {
      final service? => UpstreamFailed(service, upstreamStatus: _int(p['upstreamStatus'])),
      null => null,
    },
    UpstreamTimedOut.info.code: (p) => switch (_text(p['service'])) {
      final service? => UpstreamTimedOut(service),
      null => null,
    },
    UpstreamUnavailable.info.code: (p) => switch (_text(p['service'])) {
      final service? => UpstreamUnavailable(service, retryAfter: _seconds(p['retryAfter'])),
      null => null,
    },
    DeadlineExceeded.info.code: (p) => const DeadlineExceeded(),
    Unavailable.info.code: (p) => Unavailable(retryAfter: _seconds(p['retryAfter'])),
    // Versions.
    VersionRequired.info.code: (p) => switch (_texts(p['sources'])) {
      final sources? => VersionRequired(sources),
      null => null,
    },
    UnsupportedVersion.info.code: (p) {
      final requested = _version(p['requested']);
      final supported = [for (final text in _texts(p['supported']) ?? const <String>[]) _version(text)];
      if (requested == null || _texts(p['supported']) == null || supported.contains(null)) return null;
      return UnsupportedVersion(requested, List.unmodifiable(supported.nonNulls));
    },
    VersionRetired.info.code: (p) => switch ((_version(p['version']), _time(p['sunset']))) {
      (final version?, final sunset?) => VersionRetired(version, sunset),
      _ => null,
    },
    VersionConflict.info.code: (p) => switch (p['values']) {
      final Map<String, Object?> values when values.values.every((v) => v is String) => VersionConflict(
        Map.unmodifiable(values.cast<String, String>()),
      ),
      _ => null,
    },
    Internal.info.code: (p) => const Internal(),
  };
}
