/// The issues that the declarations of an endpoint imply.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../paging/paging_checks.dart';

/// The validation kinds that the parse of each incoming contract can give.
const _validation = <IssueInfo>{
  Required.info,
  UnknownField.info,
  TypeMismatch.info,
  NullNotAllowed.info,
  TooSmall.info,
  TooLarge.info,
  NotMultipleOf.info,
  InvalidFormat.info,
  NotOneOf.info,
  NoVariantMatched.info,
  DuplicateItem.info,
  Inconsistent.info,
  TooDeep.info,
  TooManyIssues.info,
};

/// The kinds that each endpoint can give: `406`, `500` and `503`.
const _always = <IssueInfo>{NotAcceptable.info, Internal.info, Unavailable.info, DeadlineExceeded.info};

/// The issues that an endpoint documents: the issues that it declares, and the issues that its declarations imply.
extension EndpointIssues on Endpoint<Object?> {
  /// The issue kinds that the declarations of this endpoint imply. The app does not list them in `issues`.
  ///
  /// The rules are:
  ///
  /// - Each endpoint: the validation kinds of the incoming contract (`422`), `TooDeep` and `TooManyIssues` (`400`),
  ///   `NotAcceptable` (`406`), `Internal` (`500`), `Unavailable` (`503`) and `DeadlineExceeded` (`504`).
  /// - A body: `Malformed` (`400`), `RequestTimedOut` (`408`), `PayloadTooLarge` (`413`) and `UnsupportedMediaType`
  ///   (`415`).
  /// - A body that can be `multipart/form-data`: the kinds of `FileUpload` (`422`). These are `FileTypeNotAllowed`,
  ///   `FileTypeMismatch` and `InvalidImage`.
  /// - `Authentication.required` or `Authentication.optional`: `AuthenticationRequired` and `AuthenticationInvalid`
  ///   (`401`), and `IdentityUnresolvable` (`403`). If the access has scopes, also `InsufficientScope` (`403`).
  /// - A feature in the access: `PaymentRequired` (`402`).
  /// - Preconditions: `PreconditionFailed` (`412`) and `PreconditionRequired` (`428`).
  /// - Idempotency that is required or optional: `IdempotencyInProgress` (`409`) and `IdempotencyKeyReused`
  ///   (`422`).
  /// - Cursor paging: `InvalidCursor`, `CursorMismatch` and `CursorExpired` (`422`).
  /// - A selection of fields: `FieldNotSelectable` (`400`).
  /// - A feature flag: `NotFound` (`404`).
  /// - A socket endpoint: `UpgradeRequired` (`426`).
  /// - A limit in `rateLimits`: `RateLimited` (`429`), and `QuotaExceeded` (`429`) for a quota. A `concurrent` limit
  ///   by endpoint gives `Unavailable` (`503`) in place of `RateLimited`. The limits of the app are not in the
  ///   endpoint, so they are not here.
  ///
  /// The features that come later add their rules: versions and resource handlers.
  Set<IssueInfo> get impliedIssues => {
    ..._validation,
    ..._bodyIssues,
    ..._accessIssues,
    if (preconditions != .none) ...{PreconditionFailed.info, PreconditionRequired.info},
    if (idempotency.mode case IdempotencyMode.required || IdempotencyMode.optional) ...{
      IdempotencyInProgress.info,
      IdempotencyKeyReused.info,
    },
    if (paging != null) ...{InvalidCursor.info, CursorMismatch.info, CursorExpired.info},
    if (fields.isAllowed) FieldNotSelectable.info,
    if (flag != null) NotFound.info,
    if (isSocket) UpgradeRequired.info,
    ..._rateLimitIssues,
    ..._always,
  };

  /// The issues of a body: the read of the body, and the files of a multipart body.
  Set<IssueInfo> get _bodyIssues => {
    if (incoming.body != .none) ...{
      Malformed.info,
      RequestTimedOut.info,
      PayloadTooLarge.info,
      UnsupportedMediaType.info,
    },
    if (incoming.body != .none && (consumes?.contains('multipart/form-data') ?? false)) ...{
      FileTypeNotAllowed.info,
      FileTypeMismatch.info,
      InvalidImage.info,
    },
  };

  /// The issues of the authentication and of the access rules.
  Set<IssueInfo> get _accessIssues => {
    if (authentication != .none) ...{
      AuthenticationRequired.info,
      AuthenticationInvalid.info,
      IdentityUnresolvable.info,
      if (access.scopes.isNotEmpty) InsufficientScope.info,
      if (access.freshAuth != null) InsufficientUserAuthentication.info,
    },
    if (access.feature != null) PaymentRequired.info,
  };

  /// The issues of the rate limits. A concurrent limit of the endpoint gives `Unavailable` in place of
  /// `RateLimited`.
  Set<IssueInfo> get _rateLimitIssues => {
    if (rateLimits.any((limit) => limit is WindowLimit || limit is ConcurrentLimit && limit.key != .endpoint))
      RateLimited.info,
    if (rateLimits.any((limit) => limit is ConcurrentLimit && limit.key == .endpoint)) Unavailable.info,
    if (rateLimits.any((limit) => limit is WindowLimit && limit.kind == .quota)) QuotaExceeded.info,
  };

  /// The issue kinds of this endpoint, grouped by status, in the sequence of the status. This is what clients can
  /// expect, and what the documents of the API show.
  ///
  /// The map has:
  ///
  /// - Each kind in `issues` and in [impliedIssues], at the status of the kind.
  /// - Each kind of a `ResponseSpec.problem`, at the status of that response. The handler gives these kinds with
  ///   that status, for example `Reply.reject(issues, status: 422)`.
  ///
  /// The map and its sets do not change.
  Map<int, Set<IssueInfo>> get documentedIssues {
    final grouped = <int, Set<IssueInfo>>{};
    for (final info in {...issues, ...impliedIssues}) {
      (grouped[info.status] ??= {}).add(info);
    }
    for (final MapEntry(key: status, value: spec) in responses.entries) {
      if (spec.isProblem) (grouped[status] ??= {}).addAll(spec.issues);
    }
    final sorted = grouped.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    return Map.unmodifiable({
      for (final MapEntry(key: status, value: infos) in sorted) status: Set.unmodifiable(infos),
    });
  }
}
