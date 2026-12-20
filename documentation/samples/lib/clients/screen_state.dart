/// The samples of the guide to each response in a Flutter app.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:treble/treble.dart' as treble;

// #docregion states
/// What a screen shows after one call. A widget switches on this value, and a test checks it with no widget.
sealed class ScreenState {
  /// Makes a state.
  const ScreenState();
}

/// `2xx` with a body: show the [body].
final class Shown extends ScreenState {
  /// Makes the state.
  const Shown(this.body);

  /// The body that the contract of the status read.
  final Object? body;
}

/// `202`: the server accepted the request, but did not finish it.
final class Pending extends ScreenState {
  /// Makes the state.
  const Pending();
}

/// `204` or `304`: nothing new to show. For `304`, show the copy in the cache.
final class Unchanged extends ScreenState {
  /// Makes the state.
  const Unchanged();
}

/// `400`, `409` or `422`: show each issue at its field, and the other issues in a banner.
final class FixInput extends ScreenState {
  /// Makes the state.
  const FixInput(this.fields, this.banner);

  /// The issues by pointer, for example `/body/text`.
  final Map<String, List<Issue>> fields;

  /// The issues of no field.
  final List<Issue> banner;
}

/// `401` after the client refreshed the token: ask the user to sign in.
final class SignIn extends ScreenState {
  /// Makes the state.
  const SignIn();
}

/// `402`: show the plan that has the [feature].
final class Upgrade extends ScreenState {
  /// Makes the state.
  const Upgrade(this.feature);

  /// The feature, or `null`.
  final String? feature;
}

/// `403`: the user cannot do this. Hide the action next time.
final class NotAllowed extends ScreenState {
  /// Makes the state.
  const NotAllowed();
}

/// `404` or `410`: the resource is not there. Remove it from the caches.
final class Missing extends ScreenState {
  /// Makes the state.
  const Missing();
}

/// `410` with `cadence.version_retired`: the app is too old. Ask the user to update it.
final class UpdateApp extends ScreenState {
  /// Makes the state.
  const UpdateApp();
}

/// `412`: the resource changed. Load it again, show the change, and ask again.
final class Reload extends ScreenState {
  /// Makes the state.
  const Reload();
}

/// `413`: the body is larger than [limit] bytes.
final class BodyTooLarge extends ScreenState {
  /// Makes the state.
  const BodyTooLarge(this.limit);

  /// The limit in bytes, or `null`.
  final int? limit;
}

/// `429`, or `503` after the retries: try again after [retryAfter].
final class TryLater extends ScreenState {
  /// Makes the state.
  const TryLater(this.retryAfter);

  /// The time to wait, or `null`.
  final Duration? retryAfter;
}

/// A bug or a failure of the server: show a general message with the [reference] for support.
final class Failed extends ScreenState {
  /// Makes the state.
  const Failed(this.reference);

  /// The request id, or `null`.
  final String? reference;
}

/// No answer that the client can use. For a write, keep the idempotency key for the next attempt.
final class Offline extends ScreenState {
  /// Makes the state.
  const Offline();
}
// #enddocregion states

// #docregion state-of
/// Gives the state of a screen for each outcome of a call.
ScreenState stateOf(treble.Result<EndpointResponse> result) => switch (result) {
  treble.Ok(value: Answered(:final body)) => Shown(body),
  treble.Ok(value: NoBody(status: 202)) => const Pending(),
  treble.Ok(value: NoBody()) => const Unchanged(),
  treble.Ok(value: final ProblemResponse problem) => _problem(problem),
  treble.Err(failure: UnexpectedResponse()) => const Failed(null),
  treble.Err() => const Offline(),
};

ScreenState _problem(ProblemResponse problem) {
  final issues = problem.issues;
  final fields = issues.byField();
  return switch (problem.status) {
    400 || 409 || 422 => FixInput(fields, issues.unclaimed(fields.keys)),
    401 => const SignIn(),
    402 => Upgrade(issues.firstOf<PaymentRequired>()?.feature),
    403 => const NotAllowed(),
    410 when issues.has<VersionRetired>() => const UpdateApp(),
    404 || 410 => const Missing(),
    412 => const Reload(),
    413 => BodyTooLarge(issues.firstOf<PayloadTooLarge>()?.limit),
    429 || 503 => TryLater(problem.meta.retryAfter),
    _ => Failed(problem.meta.requestId),
  };
}
// #enddocregion state-of
