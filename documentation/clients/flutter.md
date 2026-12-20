# Each response in a Flutter app

Show the right screen for each status that a cadence service can give: a form with an issue at each field, an
upgrade prompt, a page to sign in again, or a message with a reference for support.

## When to use it

Use this page when you write the screens of a Flutter app, or another Dart user interface, on top of the
[Dart client](dart-client.md). The client gives each outcome as a value. This page changes each value into a state
of a screen.

## Setup

Make one sealed type of states. A widget switches on it, and a test checks it with no widget:

<!-- sample: ../samples/lib/clients/screen_state.dart#states -->
```dart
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
```

Make the state from the result of each call. The client already sent the request again for the outcomes that can
change, so this function sees only the final outcome:

<!-- sample: ../samples/lib/clients/screen_state.dart#state-of -->
```dart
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
```

In the widget, call `stateOf` from your state management or from a `FutureBuilder`, and give one widget for each
state in `build`. A `switch` on a sealed type is exhaustive, so a new state stops each screen that does not show
it.

## What to do for each status

| Status | Typical issue codes | What the app does | The client sends it again |
|---|---|---|---|
| `200`, `201` | | Show the body. Keep the `etag` to change the resource later. `meta.location` is the URL of a new resource | |
| `202` | | Show the work as pending | |
| `204`, `304` | | Nothing new. For `304`, show the copy in the cache | |
| `422` | The validation codes, for example `cadence.required` | Show each issue at its field, and the other issues in a banner. Do not send it again: the input must change | No |
| `400` | `cadence.malformed`, `cadence.unsupported_version`, and the kinds of your domain with this status | A bad form gives `422`, so a code of the framework here is a bug in the app. Show an issue of your domain as for `422` | No |
| `401` | `cadence.authentication_required` | The client calls `onUnauthorized` one time to refresh the token. If the status stays, ask the user to sign in | One time, after a refresh |
| `402` | `cadence.payment_required` | Show the plan that has the feature | No |
| `403` | `cadence.forbidden`, the rules of your domain | Tell the user that they cannot do this. Hide the action next time | No |
| `404` | `cadence.not_found` | The resource is not there, or the user cannot see it. Show both in the same way | No |
| `409` | The conflicts of your domain | Show the issue. An issue with a pointer goes at its field | No |
| `409` | `cadence.idempotency_in_progress`, a concurrent update | The same request is still in progress. The client waits, and sends it again with the same key | Yes |
| `410` | `cadence.version_retired` | The app is too old. Ask the user to update it | No |
| `412` | `cadence.precondition_failed` | The resource changed. Load it again, show the change, and ask the user again | No |
| `413` | `cadence.payload_too_large` | Tell the user the limit | No |
| `406`, `415`, `428` | | A bug in the app. Log it with the request id | No |
| `429` | `cadence.rate_limited` | Wait for `Retry-After`. For a quota, tell the user when it resets | If `Retry-After` is short |
| `500` | `cadence.internal` | Show a general message with the request id | Only a safe method or a request with a key |
| `502`, `503`, `504` | `cadence.upstream_failed`, `cadence.unavailable` | Try again later | Yes |
| `Err` | | No answer. For a write, keep the idempotency key for the next attempt | Yes, if the repeat is safe |

For each response:

- If `meta.replayed` is `true`, the response is the original response. Show it as the original.
- If `meta.deprecation` or `meta.sunset` is there, log it one time for each endpoint. `onDeprecation` of the client
  gets each one.

## Forms

The contracts package is shared, so the app checks a form with the same rules as the server, before it sends it.
The issues have the same codes and pointers as the issues of the server, so one function shows both:

- `FixInput.fields['/body/text']` gives the issues of the text field. Give them to the `errorText` of its
  `InputDecoration`.
- `FixInput.banner` gives the issues of no field, for example `cadence.forbidden`.
- Use the text of your app for each code that users see often. See
  [Handle the issues of your domain](dart-client.md#handle-the-issues-of-your-domain). The problem body also has the
  English message of the server for each issue, in `problem.data`.

A form makes one idempotency key for each submission, and keeps it for each attempt. If the call gives `Err`, the
user can press the button again: the same key gives the original answer if the first attempt succeeded.

## Tests

The states are plain Dart, so `MkWire` from treble and `CadenceAnswer` test each status with no widget:

<!-- sample: ../samples/test/clients_screen_state_test.dart#test -->
```dart
late MkWire wire;
late CadenceClient client;

setUp(() {
  wire = MkWire();
  client = CadenceClient(
    api: treble.Api(base: Uri.parse('https://notes.test'), wire: wire),
    issues: notesIssues,
    retry: const ClientRetry.none(),
  );
});

Future<ScreenState> answer(MkAnswer answer) async {
  wire.next(answer);
  return stateOf(await _export(client, const IncomingFetchNote('nte_1')));
}

Future<ScreenState> problem(int status, IssueKind kind, {IssuePath at = .root}) =>
    answer(CadenceAnswer.problem(status, [Issue(kind, at: at)]));

test('each success has its state', () async {
  expect(await answer(CadenceAnswer.of(200, Note.contract, const Note('Buy milk'))), isA<Shown>());
  expect(await answer(MkAnswer(status: 202)), isA<Pending>());
  expect(await answer(MkAnswer(status: 204)), isA<Unchanged>());
});

test('each problem has its state', () async {
  final fix = await problem(409, const TextTaken('Buy milk'), at: IssuePath.body / 'text');
  expect(fix, isA<FixInput>().having((s) => s.fields.keys, 'fields', ['/body/text']));
  final input = await problem(422, const Required(), at: IssuePath.body / 'text');
  expect(input, isA<FixInput>().having((s) => s.fields.keys, 'fields', ['/body/text']));
  expect(await problem(402, const PaymentRequired(feature: 'export')), isA<Upgrade>());
  expect(await problem(404, const NotFound('note', id: 'nte_1')), isA<Missing>());
  expect(await problem(413, const PayloadTooLarge(1024)), isA<BodyTooLarge>().having((s) => s.limit, 'limit', 1024));
  expect(await problem(412, const PreconditionFailed('if-match')), isA<Reload>());
});

test('a status that the endpoint does not document is a failure, not a crash', () async {
  expect(await answer(MkAnswer(status: 201)), isA<Failed>());
});
```

## Limits

- The samples package has no Flutter SDK, so this page has no widget code. The states and `stateOf` are the part
  that a test checks.
- There is no widget for issues in cadence, and no check that an app handles each status.
