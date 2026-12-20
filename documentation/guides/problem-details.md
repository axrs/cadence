# The problem format

Each error response of a cadence service has the same shape: a problem document of RFC 9457, with a list of
issues. This page is for the authors of an API and for its clients. It tells what the format is, why cadence uses
it, and how to read it.

## An example

A `POST /nodes/body` with a title of 41 characters, where the limit is 40, gives:

<!-- golden: from_content 422 -->
```json
{
  "type": "about:blank",
  "title": "The request cannot be processed",
  "status": 422,
  "requestId": "<request>",
  "issues": [
    {
      "code": "cadence.too_large",
      "source": "body",
      "pointer": "/body/title",
      "message": "Must be at most 40 characters",
      "params": {
        "measure": "length",
        "limit": 40,
        "inclusive": true
      },
      "received": "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
    }
  ]
}
```

The `Content-Type` is `application/problem+json`. Each example on this page is a response of the
[showcase](../../examples/showcase/README.md), which runs the same requests on each runtime. The `requestId` is a
mark here: a real response has an id such as `req_` and 24 hexadecimal digits.

## The standard

RFC 9457, *Problem Details for HTTP APIs*, replaces RFC 7807 with the same format. It defines a JSON object with
these members:

| Member | Meaning | What cadence sends |
|---|---|---|
| `type` | A URI that names the type of problem | `about:blank`: the status tells the type |
| `title` | A short text for a person, the same for each problem of the type | The English text of the status, or of the language of the client |
| `status` | The HTTP status | The status of the response |
| `detail` | A text for this problem | Not sent. Each issue has its own `message` |
| `instance` | A URI for this problem | Not sent. `requestId` names the request |

A problem can have **extension members**. cadence adds two: `requestId` and `issues`. The media types are
`application/problem+json`, and `application/problem+cbor` if the app has the codec of `cadence_cbor`. IANA
does not register `application/problem+cbor`.

## The issues

The list `issues` has one entry for each problem with the request. A request with three wrong fields gets one
response with three issues, not three responses.

| Member | Meaning |
|---|---|
| `code` | The kind of the issue, for example `cadence.not_found`. It does not change between versions |
| `source` | The part of the request or of the server: `path`, `query`, `header`, `cookie`, `body`, `auth`, `resource`, `store`, `upstream` or `internal` |
| `pointer` | Where the issue is, as a JSON Pointer (RFC 6901) that starts with the source: `/body/title`, `/query/limit`, `/header/if-match`. Not sent when the issue is about the whole request |
| `message` | A text for a person, in the language of `Accept-Language` |
| `params` | The values of the kind, for example the `limit`. The `code` and the `params` are the data for a program |
| `received` | The value that the server got, cut to a short length. Never sent for a header, a cookie or a `SensitiveField`, and never a map or a list for the issue of a `Refined` rule or a duplicate item. It is sent in production also: wrap each secret field in `SensitiveField` (see [Security](security.md#a-problem-sends-back-the-value-that-broke-a-rule)) |
| `hint` | One help for the client: `didYouMean`, `expected`, `allowedValues`, `because`, `retryAfter` or `availableIn` |

### The codes

The codes of the framework start with `cadence.`. If the app has a namespace (the key `namespace` of
`cadence.yaml`), they start with it instead: `shop.not_found`. The codes of the domain of the app are the app's own,
for example `notes.locked`. Each code of the framework is in the [list of the issues](../reference/issues.md). An app
adds its own kinds with `IssueInfo`: see [Checked and issues](../concepts/checked-and-issues.md#domain-issues).

### What stays on the server

Some kinds are internal. An exception in a handler, or a response that does not agree with its contract, gives one
issue only:

<!-- golden: safety net 500 -->
```json
{
  "type": "about:blank",
  "title": "An internal error occurred",
  "status": 500,
  "requestId": "<request>",
  "issues": [
    {
      "code": "cadence.internal",
      "source": "internal",
      "message": "An internal error occurred"
    }
  ]
}
```

The log and the trace of the request keep the full issue, with the exception and the stack. Give the `requestId`
to the team of the API: it finds the trace. Some params also stay on the server. For example, a `401` for a token
that is not correct does not tell why it is not correct, so an attacker cannot learn about the tokens.

## Why cadence uses it

| Reason | What it gives |
|---|---|
| One shape for each error | A client has one parser for each status, also for the errors of the framework, for example a `404` of a path with no route |
| Codes for programs | A client branches on `code` and `params`. The texts can change, and come in other languages |
| Every issue at once | A form shows each wrong field after one request |
| Pointers into the request | A client puts each issue at its field, with no parse of the text |
| A standard | API gateways, OpenAPI tools and HTTP clients know `application/problem+json` |

## Compared with other formats

| Format | Good | Not so good |
|---|---|---|
| A problem of RFC 9457, with `issues` | A standard; one shape for each status; many issues with pointers | The `issues` member is an extension, so a generic tool shows only the `title` |
| An ad hoc `{"error": "…"}` | Small | Each API has its own shape. A text only, so a client parses the text, and gets one error at a time |
| JSON:API `errors` | A list, with `code`, `source.pointer` and `meta` | Only for a JSON:API service. The media type is `application/vnd.api+json` |
| The GraphQL `errors` list | A list, with `path` and `extensions` | The status is often `200`, so the HTTP tools do not see the error |
| `google.rpc.Status` | Typed `details`, for gRPC and HTTP | Its own codes in place of the HTTP status. The types of `details` come from Protocol Buffers |

## How to read a problem

1. **Ask for JSON.** Send `Accept: application/json`. The engine gives a problem in the problem type of the same
   codec, `application/problem+json`. If the client accepts no media type of the app, the app gives the fallback
   type, or a `406` if it is strict.
2. **Tell a problem from a success.** Look at the `Content-Type`: a problem has `application/problem+json`. Do not
   look only at the status: a `200` never has a problem, but a `404` can be a correct answer for your screen.
3. **Branch on `code`.** Never on `title` or `message`: they change with the language and between versions.
4. **Show each issue at its field.** Use the `pointer`. An issue with no pointer is about the whole request.
5. **Wait before you try again.** A `429` or a `503` has `Retry-After`, in seconds. Do not try again before it.
   See [Rate limits](rate-limits.md).
6. **Expect new codes.** A newer server can add a code. Show a general text for a code that you do not know, and do
   not fail.

### In Dart

`cadence_treble` reads each issue back into its typed kind. An unknown code becomes an `UnknownIssue`:

<!-- sample: ../samples/lib/guides/problem_details.dart#fields -->
```dart
/// Gives the texts that a form shows at each field, from the issues of a [problem].
///
/// The key is the pointer of the issue, for example `/body/title`. The key of an issue with no pointer is the
/// empty text: the issue is about the whole request.
Map<String, List<String>> fieldErrors(ProblemResponse problem) {
  final errors = <String, List<String>>{};
  for (final issue in problem.issues) {
    (errors[issue.pointer ?? ''] ??= []).add(textOf(issue.kind));
  }
  return errors;
}

/// Gives the text for the [kind]. The kind comes from the `code` and the `params`, not from the `message`.
String textOf(IssueKind kind) => switch (kind) {
  TooLarge(:final bound) => 'Use at most ${bound.limit} characters.',
  Required() => 'Fill in this field.',
  RateLimited(:final retryAfter) => 'Try again in ${retryAfter.inSeconds} seconds.',
  UnknownIssue(:final code) => 'The server refused the value ($code).',
  _ => 'The value is not correct.',
};
```

If the API has a namespace, give it to the catalog: `IssueCatalog.standard(namespace: 'shop')`. See
[the Dart client](../clients/dart-client.md).

For the issues of your own domain, with a `switch` that the compiler checks, see
[Handle the issues of your domain](../clients/dart-client.md#handle-the-issues-of-your-domain).

### In TypeScript

```ts
type Issue = {
  code: string;
  source: string;
  pointer?: string;
  message?: string;
  params?: Record<string, unknown>;
};

type Problem = { type: string; title: string; status: number; requestId?: string; issues: Issue[] };

async function send(request: Request): Promise<unknown> {
  const response = await fetch(request);
  if (response.headers.get("content-type")?.startsWith("application/problem+json")) {
    const problem = (await response.json()) as Problem;
    const byField = new Map<string, Issue[]>();
    for (const issue of problem.issues) {
      const key = issue.pointer ?? "";
      byField.set(key, [...(byField.get(key) ?? []), issue]);
    }
    throw Object.assign(new Error(problem.title), { problem, byField });
  }
  return response.json();
}
```

### With curl

```sh
curl -i -H 'accept: application/json' https://api.example.com/products/prd_missing
```

```text
HTTP/1.1 404 Not Found
content-type: application/problem+json
vary: Accept
x-request-id: req_5f0c2a9b1e7d4c3a8b6e0f12
```

## Examples for each status

The statuses below come from the decision diagram of the engine. Each body is a golden response of the showcase.

### 400: the body is not well formed

<!-- golden: from_content 400 -->
```json
{
  "type": "about:blank",
  "title": "The request is invalid",
  "status": 400,
  "requestId": "<request>",
  "issues": [
    {
      "code": "cadence.malformed",
      "source": "body",
      "pointer": "/body",
      "message": "The json is not well formed at byte 1",
      "params": {
        "format": "json",
        "offset": 1
      }
    }
  ]
}
```

### 401: no credentials

<!-- golden: is_authorized 401 -->
```json
{
  "type": "about:blank",
  "title": "Authentication is required",
  "status": 401,
  "requestId": "<request>",
  "issues": [
    {
      "code": "cadence.authentication_required",
      "source": "auth",
      "message": "Authentication is required"
    }
  ]
}
```

### 403: the caller has no permission

<!-- golden: is_forbidden 403 -->
```json
{
  "type": "about:blank",
  "title": "The request is forbidden",
  "status": 403,
  "requestId": "<request>",
  "issues": [
    {
      "code": "cadence.forbidden",
      "source": "auth",
      "message": "You do not have permission"
    }
  ]
}
```

### 404: the resource does not exist

<!-- golden: missing 404 -->
```json
{
  "type": "about:blank",
  "title": "The resource was not found",
  "status": 404,
  "requestId": "<request>",
  "issues": [
    {
      "code": "cadence.not_found",
      "source": "resource",
      "message": "The resource does not exist",
      "params": {
        "resource": "resource",
        "id": "nothing"
      }
    }
  ]
}
```

### 405: the path has no route for the method

The response also has `Allow: GET, HEAD, OPTIONS`.

<!-- golden: is_method_allowed 405 -->
```json
{
  "type": "about:blank",
  "title": "The method is not allowed",
  "status": 405,
  "requestId": "<request>",
  "issues": [
    {
      "code": "cadence.method_not_allowed",
      "source": "resource",
      "message": "The method PATCH is not allowed. Use GET, HEAD, OPTIONS",
      "params": {
        "method": "PATCH",
        "allowed": [
          "GET",
          "HEAD",
          "OPTIONS"
        ]
      }
    }
  ]
}
```

### 406: no media type of the app agrees with `Accept`

<!-- golden: accept_matches 406 -->
```json
{
  "type": "about:blank",
  "title": "No acceptable media type is available",
  "status": 406,
  "requestId": "<request>",
  "issues": [
    {
      "code": "cadence.not_acceptable",
      "source": "header",
      "pointer": "/header",
      "message": "No media type in the Accept header is available",
      "params": {
        "accept": "text/csv",
        "available": [
          "application/json",
          "application/cbor"
        ]
      }
    }
  ]
}
```

### 409: the request conflicts with the state of the resource

<!-- golden: conflict 409 -->
```json
{
  "type": "about:blank",
  "title": "The request conflicts with the current state",
  "status": 409,
  "requestId": "<request>",
  "issues": [
    {
      "code": "cadence.conflict",
      "source": "resource",
      "message": "Conflicts with the current state"
    }
  ]
}
```

### 413: the body is too large

<!-- golden: is_content_too_large 413 -->
```json
{
  "type": "about:blank",
  "title": "The content is too large",
  "status": 413,
  "requestId": "<request>",
  "issues": [
    {
      "code": "cadence.payload_too_large",
      "source": "body",
      "pointer": "/body",
      "message": "Must be at most 64 bytes",
      "params": {
        "limit": 64
      }
    }
  ]
}
```

### 428: a precondition is required

<!-- golden: precondition required 428 -->
```json
{
  "type": "about:blank",
  "title": "A precondition is required",
  "status": 428,
  "requestId": "<request>",
  "issues": [
    {
      "code": "cadence.precondition_required",
      "source": "header",
      "pointer": "/header/if-match",
      "message": "The If-Match header is required",
      "params": {
        "header": "If-Match"
      }
    }
  ]
}
```

### 429 and 503: try again later

A `429` has the code `cadence.rate_limited`, a `Retry-After` header and the `RateLimit` headers. The showcase has
no golden response of it: its key is the address of the client, which is different on each runtime. See
[Rate limits](rate-limits.md#the-response).
