# Cookies

Set a cookie in a response with safe defaults, and remove it again. This page describes cadence 0.1, a pre-release.

## When to use it

When a browser calls the app and the app keeps state for it: a session id, a preference, a flag of a form. A
backend for a front end keeps the token of the user on the server and gives the browser only a cookie. Do not write
`Set-Cookie` as a raw header: `SetCookie` checks the name, the value and the attributes, and gives a `Fail` for a
cookie that a browser would refuse or read incorrectly.

## Setup

Make the cookie with `SetCookie.of`, and add it to the reply with `Reply.cookie`. `SetCookie.of` gives a
`Checked<SetCookie>`, so `Reply.from` turns a `Fail` into a failure of the request:

<!-- sample: ../samples/lib/guides/cookies.dart#sign-in -->
```dart
/// Makes a session, and gives its id to the browser in the cookie `__Host-session`.
final class SignInHandler extends ActionHandler<void> {
  /// Makes the handler.
  const SignInHandler(this.newSessionId);

  /// Makes the id of a new session.
  final String Function() newSessionId;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    // The defaults are the prefix __Host-, Path=/, Secure, HttpOnly and SameSite=Lax.
    final cookie = SetCookie.of('session', newSessionId(), maxAge: const Duration(hours: 8));
    return Reply.from(cookie, (cookie) => Reply.seeOther(Uri(path: '/')).cookie(cookie));
  }
}
```

The response has the header:

```http
Set-Cookie: __Host-session=ses_1; Path=/; Max-Age=28800; Secure; HttpOnly; SameSite=Lax
```

To remove a cookie, send `SetCookie.expire` with the same name, prefix, path and domain:

<!-- sample: ../samples/lib/guides/cookies.dart#sign-out -->
```dart
/// Removes the cookie `__Host-session` from the browser.
final class SignOutHandler extends ActionHandler<void> {
  /// Makes the handler.
  const SignOutHandler();

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async =>
      Reply.from(SetCookie.expire('session'), (cookie) => const Reply.noContent().cookie(cookie));
}
```

Call `cookie` one time for each cookie. Each cookie is its own `Set-Cookie` header on each runtime: shelf, relic,
`cadence_server`, dart_frog and AWS Lambda (API Gateway REST APIs in `multiValueHeaders`, HTTP APIs and function
URLs in `cookies`). A request reads a cookie with `cookie` in its contract (see
[Contracts](../concepts/contracts.md)).

## Options

The options of `SetCookie.of`. `SetCookie.expire` has the same options, apart from `maxAge`.

| Option | Type | Default | What it does |
|---|---|---|---|
| `prefix` | `CookiePrefix` | `.host` | `.host` adds `__Host-`: the cookie needs `Secure` and `Path=/`, has no `Domain`, and only the host that set it gets it. `.secure` adds `__Secure-`, which needs `Secure`. `.none` adds nothing |
| `path` | `String` | `/` | The `Path` attribute. It starts with `/` |
| `domain` | `String?` | none | The `Domain` attribute. Without it, only the host that set the cookie gets it. The prefix `__Host-` does not allow it |
| `maxAge` | `Duration?` | none | The `Max-Age` attribute, in seconds. Without it, the cookie is a session cookie, and the browser removes it when it closes |
| `httpOnly` | `bool` | `true` | `HttpOnly`: the scripts of the page cannot read the cookie |
| `secure` | `bool` | `true` | `Secure`: the browser sends the cookie only over HTTPS |
| `sameSite` | `SameSite` | `.lax` | `Lax` sends the cookie when the user follows a link from another site, but not with a `POST` from another site. `.strict` sends it only from the same site. `.none` sends it always, and needs `Secure` |

Give the name without the prefix: `SetCookie.of('session', …)` gives the cookie `__Host-session`, and the
`name` of the `SetCookie` is the full name. A request reads the full name, for example `r.cookie('__Host-session',
…)`.

## Issues and statuses

A `SetCookie` that is not correct is a fault of the app, so `SetCookie.of` and `SetCookie.expire` give a `Fail` with
one `ContractViolation` for `Set-Cookie`, with the status `500`. The client sees only `cadence.internal`. The log
shows the causes, all of them at one time:

| Cause | Pointer | When |
|---|---|---|
| `Required` | `/name` | The name is empty |
| `InvalidFormat` | `/name` | The name has a character that is not a token character of RFC 9110, for example a space |
| `Inconsistent` | `/name` | The name starts with `__Host-` or `__Secure-`. Use `prefix` |
| `InvalidFormat` | `/value` | The value has a character that RFC 6265 does not allow: a space, `"`, `,`, `;`, `\`, a control character or a character that is not ASCII. Encode the value, for example with base64url |
| `TooLarge` | `/value` | The name and the value together are more than 4096 bytes |
| `InvalidFormat` | `/path`, `/domain` | The path does not start with `/`, or has a `;`. The domain has a character that is not a letter, a digit, `-` or `.` |
| `TooSmall` | `/maxAge` | `maxAge` is less than zero |
| `Inconsistent` | `/secure`, `/path`, `/domain`, `/sameSite` | The prefix needs `Secure`, `Path=/` or no `Domain`, or `SameSite=None` has no `Secure` |

A `Reject` sets no cookie: `Reply.cookie` gives a `Reject` back with no change. A failure does not change the state
of the browser.

## Tests

Send a request with `MkApp`, and check each `Set-Cookie` header with `hasHeader`:

<!-- sample: test/cookies_test.dart#test -->
```dart
void main() {
  final app = MkApp<CookieDeps>(
    routes: cookieRoutes,
    dependencies: (newSessionId: () => 'ses_1'),
    work: const UnitOfWork.none(reason: 'the sessions are not stored'),
  );

  test('a sign-in sets the session cookie with the safe defaults', () async {
    final res = await app.send(MkRequest.post('/sign-in'));
    expect(res, hasStatus(303));
    expect(
      res,
      hasHeader('set-cookie', ['__Host-session=ses_1; Path=/; Max-Age=28800; Secure; HttpOnly; SameSite=Lax']),
    );
  });

  test('a sign-out removes the cookie', () async {
    final res = await app.send(MkRequest.post('/sign-out'));
    expect(res, hasHeader('set-cookie', [startsWith('__Host-session=; Path=/; Max-Age=0;')]));
  });

  test('a name that is not correct gives a Fail, and no exception', () {
    expect(SetCookie.of('my session', 'ses_1'), isA<Fail<SetCookie>>());
  });
}
```

## Limits

- A browser sends a `Secure` cookie, and a cookie with a prefix, only over HTTPS, or to `localhost` in most
  browsers. If a local test over plain HTTP needs the cookie, use `prefix: .none` and `secure: false`.
- An AWS Application Load Balancer without multi-value headers joins the values of `Set-Cookie` into one header.
  Turn on multi-value headers on the target group if a response sets more than one cookie.
- The logs and the traces never show the value of a cookie: the redaction removes the value of `Set-Cookie` (see
  [Logs](../operations/logs.md)).
- cadence does not sign or encrypt a cookie. Keep the data on the server, and give the browser only an opaque id.
- For a session with a store, use `Sessions` (see
  [Browser sessions](authentication.md#browser-sessions)). The engine then refuses a write from another site (see
  [Writes from another site](authentication.md#writes-from-another-site)).

