/// The issues that the declarations of an endpoint imply.
library;

import 'package:cadence_contract/cadence_contract.dart';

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
const _always = <IssueInfo>{NotAcceptable.info, Internal.info, Unavailable.info};

/// The issues that an endpoint documents with no work from the app.
extension EndpointIssues on Endpoint<Object?> {
  /// The issue kinds that the declarations of this endpoint imply. The app does not list them in `issues`.
  ///
  /// The rules are:
  ///
  /// - Each endpoint: the validation kinds of the incoming contract (`400`), `NotAcceptable` (`406`), `Internal`
  ///   (`500`) and `Unavailable` (`503`).
  /// - A body: `Malformed` (`400`), `PayloadTooLarge` (`413`) and `UnsupportedMediaType` (`415`).
  /// - `Authentication.required` or `Authentication.optional`: `AuthenticationRequired` and `AuthenticationInvalid`
  ///   (`401`), and `IdentityUnresolvable` (`403`). If the access has scopes, also `InsufficientScope` (`403`).
  /// - A feature in the access: `PaymentRequired` (`402`).
  /// - Preconditions: `PreconditionFailed` (`412`) and `PreconditionRequired` (`428`).
  /// - Idempotency that is required or optional: `IdempotencyInProgress` (`409`) and `IdempotencyKeyReused`
  ///   (`422`).
  ///
  /// The features that come later add their rules: pagination, rate limits, versions and resource handlers.
  Set<IssueInfo> get impliedIssues => {
    ..._validation,
    if (incoming.body != BodyRule.none) ...{Malformed.info, PayloadTooLarge.info, UnsupportedMediaType.info},
    if (authentication != Authentication.none) ...{
      AuthenticationRequired.info,
      AuthenticationInvalid.info,
      IdentityUnresolvable.info,
      if (access.scopes.isNotEmpty) InsufficientScope.info,
    },
    if (access.feature != null) PaymentRequired.info,
    if (preconditions != Preconditions.none) ...{PreconditionFailed.info, PreconditionRequired.info},
    if (idempotency.mode case IdempotencyMode.required || IdempotencyMode.optional) ...{
      IdempotencyInProgress.info,
      IdempotencyKeyReused.info,
    },
    ..._always,
  };
}
