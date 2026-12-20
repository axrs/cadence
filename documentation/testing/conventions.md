# Convention checks and coverage

Run one check that tests each convention of an app: the secure defaults, the redaction of secrets, the contract
snapshots, the rate-limit headers, idempotency, pagination and the job contracts. Then see which paths and which
issues your tests cover.

## When to use it

| The question | Use |
|---|---|
| Does the app follow each convention of cadence? | `expectConventions` |
| Does one route follow one convention? | `expectSecureDefaults`, `expectRedacted`, `expectIdempotent`, `expectPagination`, `expectRateLimitHeaders` |
| Does each path of an endpoint stop at the correct node? | `haltedAt` and `visited` |
| Does a test give each issue that an endpoint declares? | `IssueCoverage` and `cadence check --issues` |
| Do the metrics have a bounded number of values? | `MkTelemetry` and `expectBoundedCardinality` |

## Setup

This endpoint saves a card. The token is a `SensitiveField`, and the endpoint requires an idempotency key:

<!-- sample: ../samples/lib/testing/conventions.dart#app -->
```dart
/// A request to save a card. The token is a secret: no log and no trace gets it.
typedef IncomingAddCard = ({String cardToken, String label});

Checked<IncomingAddCard> _readCard(ObjectReader f) {
  final token = f.required('cardToken', const SensitiveField(TextRule(minLength: 16, maxLength: 64)));
  final label = f.required('label', const TextRule(minLength: 1, maxLength: 40));
  return f.build(() => (cardToken: token.value, label: label.value));
}

Checked<IncomingAddCard> _readAddCard(RequestReader r) {
  final body = r.body(const ObjectRule<IncomingAddCard>(_readCard));
  return r.build(() => body.value);
}

/// `POST /cards`: saves a card. A retry with the same key gets the same answer.
const addCard = Endpoint<IncomingAddCard>.post(
  '/cards',
  name: 'AddCard',
  incoming: RequestContract(name: 'IncomingAddCard', read: _readAddCard, body: .required),
  authentication: .required,
  idempotency: Idempotency.required(retention: Duration(hours: 24)),
  responses: {204: ResponseSpec.empty()},
  issues: {Conflict.info},
);

/// Saves the label of the card. A label that is there already gives `409`.
final class AddCardHandler extends ActionHandler<IncomingAddCard> {
  /// Makes the handler.
  const AddCardHandler(this.labels);

  /// The labels of the saved cards.
  final Set<String> labels;

  @override
  Future<Reply> handle(IncomingAddCard incoming, RequestContext ctx) async =>
      labels.add(incoming.label) ? const Reply.noContent() : Reply.fail(const Conflict(reason: 'label_taken'));
}

/// The routes of the sample.
const cardRoutes = <Route<Object?, Set<String>>>[Route<IncomingAddCard, Set<String>>.of(addCard, AddCardHandler.new)];
```

## One check for the whole app

<!-- sample: ../samples/test/testing_conventions_test.dart#conventions -->
```dart
MkRequest cardRequest(String label) =>
    MkRequest.post('/cards', data: {'cardToken': 'tok_4242424242424242', 'label': label});

MkApp<Set<String>> appOf({IssueCoverage? coverage, Observability? observability}) => MkApp(
  routes: cardRoutes,
  deps: <String>{},
  authenticator: MkAuthenticator.as('usr_ana'),
  coverage: coverage,
  observability: observability,
);

test('the cards API follows each convention', () async {
  final report = await expectConventions(
    appOf(),
    seeds: ConventionSeeds(
      idempotent: {
        'AddCard': IdempotentSeed(request: cardRequest('Work'), mutated: cardRequest('Home')),
      },
      snapshots: 'test/contracts/cards',
    ),
  );
  expect(report.ran, containsAll(['expectSecureDefaults', 'expectRedacted', 'expectIdempotent(AddCard)']));
});
```

`expectConventions` runs each check that applies, in this sequence:

1. `expectSecureDefaults` on each route.
2. `expectRedacted` on each route.
3. `expectContractSnapshots`, in the folder `seeds.snapshots`.
4. The rate-limit headers, with one request to each route that has limits.
5. `expectIdempotent` for each endpoint that uses idempotency keys in a header.
6. `expectPagination` for each endpoint with paging.
7. `expectJobContracts`, if the app has jobs.

A check that needs a seed, and has none, is in `report.skipped` with its reason. The function prints the report, so
a skipped check is never silent.

| `ConventionSeeds` | What it gives |
|---|---|
| `authenticate` | Adds credentials to a request, so that the checks go past the authentication |
| `allow` | The failures of `expectSecureDefaults` that the team allows, by `SecureRule` and route name |
| `idempotent` | An `IdempotentSeed(request:, mutated:, failing:)` for each endpoint with keys |
| `pages` | A `PageSeed(seed:, insert:, request:)` for each endpoint with paging |
| `snapshots` | The folder of the contract snapshots. The default is `test/contracts`; `null` skips the check |

## One check at a time

<!-- sample: ../samples/test/testing_conventions_test.dart#single -->
```dart
test('one check at a time', () async {
  final app = appOf();
  await expectSecureDefaults(app);
  await expectRedacted(app); // No log line and no trace has the card token.
  await expectIdempotent(
    app,
    addCard,
    request: cardRequest('Work'), // With no key: the check adds a new key for each step.
    mutated: cardRequest('Home'),
  );
});
```

| `SecureRule` | What `expectSecureDefaults` checks |
|---|---|
| `headers` | Each response has the secure headers, and no `Server` and no `X-Powered-By` |
| `noStore` | A response to an authenticated caller has `Cache-Control: no-store`, unless the endpoint has a private cache policy |
| `internalErrors` | A `500` shows only `cadence.internal` and the request id |
| `cors` | An origin that is not allowed gets no `Access-Control-Allow-Origin` |
| `limits` | A URI, headers, a body and a depth that are too large give `414`, `431`, `413` and `400` |
| `publicDocs` | In production, the OpenAPI document is not open to each caller |
| `crossSite` | A write from another site gets `403` on each endpoint whose authenticator reads a cookie |
| `dotSegments` | A path with `...` or `..%5C` gets `400` at `has_dot_segments`, on each route with no `Route.allowDotSegments` |

`expectRedacted` sends a canary value (it starts with `redactionCanary`) in each header, query parameter and
`SensitiveField` that the redaction covers, and in each standard name of `Redaction`. Thus it finds a redaction whose
`headers:` or `queryParams:` replaced the standard names. `MkApp.of` keeps the redaction of the app, so the check
tests the real rule. A list with `unique` or `uniqueBy` gets two equal canaries, so the check of duplicates sees them
too. If a log line or a trace has a canary, the test fails. If the canary comes from the body, the field is already a
`SensitiveField`, and the message says to look at the rule around it or at the handler.

`expectIdempotent` takes the request with no key, and adds a new key for each of its seven steps. The guides to
[idempotency](../guides/idempotency.md), [pagination](../guides/pagination.md) and
[rate limits](../guides/rate-limits.md) show the other checks.

## Node coverage and issue coverage

Each request goes through the nodes of the decision diagram. The tests of cadence cover each node. Your tests
cover the paths of your endpoints: check the node where each path stops with `haltedAt`, and the nodes that it
passes with `visited`.

A strict `MkApp` also records the domain issues of each response in an `IssueCoverage`. The default,
`IssueCoverage.shared`, writes the records to `.dart_tool/cadence/issue_coverage/`. `cadence check --issues` then
compares them with the `issues` of each endpoint, and lists each declared issue that no test gives:

<!-- sample: ../samples/test/testing_conventions_test.dart#coverage -->
```dart
test('each path of AddCard stops at its node, and the coverage records the domain issues', () async {
  final coverage = IssueCoverage.memory();
  final app = appOf(coverage: coverage);
  MkRequest keyed(String label, String key) => cardRequest(label).idempotencyKey('key_${key * 16}');

  final noKey = await app.send(cardRequest('Work'));
  expect(noKey, hasIssue(code: 'cadence.required', pointer: '/header/idempotency-key'));
  expect(noKey.trace, haltedAt(.fromContent));
  expect((await app.send(keyed('Work', 'a'))).trace, visited([.checkIdempotency, .handle]));
  final taken = await app.send(keyed('Work', 'b'));
  expect(taken, hasIssue(code: 'cadence.conflict'));

  // A record has only the domain issues. The `422` of the missing key is an issue of the framework.
  final record = coverage.records.single;
  expect((record.endpoint, record.status, record.codes.join()), ('AddCard', 409, 'cadence.conflict'));
});
```

If a test cannot give an issue, put the issue in `Endpoint.untested` with the reason. Issues of the framework, for
example the `422` of a missing key, are not in the records, because the tests of cadence cover them.

## Telemetry

<!-- sample: ../samples/test/testing_conventions_test.dart#telemetry -->
```dart
test('the metrics have a bounded number of values for each dimension', () async {
  final telemetry = MkTelemetry();
  final app = appOf(observability: telemetry.observability);
  for (var i = 0; i < 20; i++) {
    await app.send(cardRequest('Card $i').idempotencyKey('key_${'$i'.padLeft(16, '0')}'));
  }
  expectBoundedCardinality(telemetry);
});

test('the metrics interceptor times each request', () async {
  final metrics = MkMetrics();
  final app = MkApp<Set<String>>(
    routes: cardRoutes,
    deps: <String>{},
    authenticator: MkAuthenticator.as('usr_ana'),
    interceptors: [MetricsInterceptor(metrics)],
  );
  await app.send(cardRequest('Work').idempotencyKey('key_0123456789abcdef'));
  expect(metrics, hasTimer('http.server.request.duration', count: 1));
});
```

`MkTelemetry` keeps the log lines and the metrics of the app. `telemetry.metric(name, dimensions)` gives a sum, and
`expectBoundedCardinality` fails if a dimension has more than 50 values, for example an id in a metric. `MkMetrics`
is a metric registry on an `MkClock`, with the matchers `hasTimer`, `hasMeter`, `hasCounter`, `hasHistogram` and
`hasGauge`.

## Limits

- `expectRedacted` checks the log lines in `app.logs` and the traces. If you give `MkApp(observability:)`, it
  checks only the traces.
- `expectConventions` does not test the logic of a handler. It tests that the handler follows the conventions.
