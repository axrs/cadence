# The mock server for front-end teams

Serve the endpoints of the app before the handlers exist, with the same contracts as the service. This page
describes cadence 0.1, a pre-release.

## When to use it

| You want | Use |
|---|---|
| A front end that works against the API before the handlers are ready | `cadence mock` |
| A test of a client against documented responses | `mockApp` in a test |
| A test of a handler | `MkApp`. See [Testing handlers with MkApp](handlers.md) |

## What the mock does

- It has the same routes, contracts, authentication and negotiation as the app. Only the handlers change.
- Each handler gives the default response of its endpoint: the lowest documented status below `400` that is not a
  problem.
- The body is the first named example of the response. If the response has no examples, the body is a sample of
  its contract with the seed, from the same sampler as `MkRequest.sample`. The same seed gives the same body.
- A request still goes through its contract, so a wrong request gets the same `422` as from the real service. A
  route that requires authentication still requires it, and `If-Match` and `Idempotency-Key` are still required
  where the endpoint requires them.
- The mock begins no unit of work and changes no store. A request gives the same answer each time.
- The OpenAPI document, the admin routes and the dev tools keep their real handlers.

## Examples

Give named examples to a response. The contract must parse each one:

<!-- sample: ../samples/lib/testing/mock_server.dart#endpoint -->
```dart
/// `GET /notes/:noteId`, with two named examples of the `200`.
static const getNote = Endpoint.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: RequestContract(name: 'IncomingGetNote', read: _readId),
  authentication: .none,
  responses: {
    200: ResponseSpec.of(
      note,
      examples: {
        'short': {'id': 'nte_1', 'text': 'Buy milk'},
        'long': {'id': 'nte_2', 'text': 'Call the bank about the card, then send the form to the office.'},
      },
    ),
  },
  issues: {NotFound.info},
);
```

## Choose a response with Prefer

| Header | Response |
|---|---|
| none | The default status, with the first example or a sample |
| `Prefer: code=404` | A documented status. For a problem status, the problem has the first issue kind of the endpoint with that status |
| `Prefer: example=long` | The example `long` of the default response |
| `Prefer: code=201, example=draft` | The example `draft` of the `201` |

A status or an example that the endpoint does not document gives `400` with `cadence.malformed` at
`/header/prefer`. The hint lists the documented statuses or the names of the examples.

## cadence mock

```sh
cadence mock --port 8081 --seed 1 --cors http://localhost:3000
```

| Option | Does |
|---|---|
| `--port <port>` | The port. The default is `PORT`, or 8080 |
| `--seed <n>` | The seed of the samples. The default is 0 |
| `--cors <origin>` | Allows a browser on the origin, and the header `Prefer` |

The command builds the app with the tooling root of `cadence.yaml`, so it needs no database, and with the
authenticator of `auth.dev`. The service must have `cadence_shelf` and `cadence_test` as dependencies. If a response
cannot be made, for example a rule that the sampler does not know and no example, the command writes each issue and
stops with 78. Give the response an example, or give the rule examples.

## mockApp in a test

<!-- sample: ../samples/test/mock_server_test.dart#test -->
```dart
final mock = mockApp(MockServer.build().valueOrNull!, seed: 1).valueOrNull!;

test('the mock gives the first example, and Prefer chooses an other response', () async {
  expect(await send(mock, MkRequest.get('/notes/nte_9')), hasData({'id': 'nte_1', 'text': 'Buy milk'}));

  final long = MkRequest.get('/notes/nte_9').header('prefer', 'example=long');
  expect(await send(mock, long), hasData(containsPair('id', 'nte_2')));

  final missing = MkRequest.get('/notes/nte_9').header('prefer', 'code=404');
  expect(await send(mock, missing), hasProblem(status: 404));
});
```

## Limits

- The mock keeps no state between requests. A `POST` does not change the answer of a later `GET`.
- The mock serves the app's own endpoints. It does not read the OpenAPI document of another service.
- The OpenAPI document does not show the examples yet.

