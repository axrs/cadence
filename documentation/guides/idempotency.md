# Idempotency keys

Let a client send a `POST` again after a timeout, and be sure that the operation happens one time.

## When to use it

A client that loses the response of a `POST` cannot know if the server did the work. With a key, the client sends
the same request again with the same `Idempotency-Key`, and gets the first response. The handler does not run
again.

`GET`, `HEAD`, `PUT` and `DELETE` are idempotent by their meaning, so they use no key. A `POST` and a `PATCH` must
declare their choice:

| Declaration | Use it when |
|---|---|
| `Idempotency.required()` | A second operation costs money or cannot be undone: a payment, an order, a message |
| `Idempotency.optional()` | Keys help, but old clients send none |
| `Idempotency.notApplicable(reason:)` | A request again is safe, for example it gives 409. The reason is in OpenAPI |

## Setup

Declare the keys on the endpoint:

<!-- sample: ../samples/lib/guides/idempotency.dart#required -->
```dart
/// `POST /transfers`. A client must send a key, because a second transfer costs real money.
const createTransfer = Endpoint<IncomingTransfer>.post(
  '/transfers',
  name: 'CreateTransfer',
  incoming: RequestContract(name: 'IncomingTransfer', read: _readTransfer, body: .required),
  authentication: .required,
  idempotency: Idempotency.required(retention: Duration(hours: 48)),
  responses: {
    201: ResponseSpec.of(Transfer.contract, headers: {'location'}),
  },
);
```

The handler needs no code for keys:

<!-- sample: ../samples/lib/guides/idempotency.dart#handler -->
```dart
/// Makes a transfer. The handler has no code for keys: the engine runs it one time for each key.
final class CreateTransferHandler extends ActionHandler<IncomingTransfer> {
  /// Makes the handler.
  const CreateTransferHandler(this.deps);

  /// The transfers.
  final BankDeps deps;

  @override
  Future<Reply> handle(IncomingTransfer incoming, RequestContext ctx) async {
    final transfer = Transfer('trf_${deps.transfers.length + 1}', to: incoming.to, amountCents: incoming.amountCents);
    deps.transfers.add(transfer);
    return Reply.created(Transfer.contract.of(transfer), location: Uri.parse('/transfers/${transfer.id}'));
  }
}
```

Give the app a unit of work and a store. The engine claims the key when the request starts, and writes the response
in the same unit of work as the operation, so both commit or neither does:

```dart
App.build(
  routes: serviceRoutes,
  root: root,
  work: const ShopUnitOfWork(),
  idempotency: IdempotencyKeys(store: (deps) => deps.keys), // PgIdempotencyStore(tx, work: work) in the bound dependencies
);
```

`App.build` fails if an endpoint uses keys and the app has no unit of work. Make the table with the file
`lib/sql/postgres/cadence_idempotency.sql` of `cadence_sql`: copy it into the migrations of your service, and apply
it with your migration tool, for example Flyway. [Step 7 of the tutorial](../tutorial/step-07.md) does all of this
on Postgres.

## A retry

| The key is… | The response |
|---|---|
| New, or its retention ended | The request runs, and the engine claims the key |
| Claimed by a request that still runs | 409 with `Retry-After: 1` |
| Completed, with the same request | The first response, with `Idempotent-Replayed: true`. The handler does not run |
| Used with a different request | 422 |

"The same request" means the same parsed request: the method, the endpoint, the version, the parameters, the
headers that the contract reads, and the body as data. JSON spacing, the order of the keys and JSON or CBOR do not
count. The engine keeps only a success. After a 4xx or a 5xx, it releases the key, so the client can correct the
request and send it again with the same key.

## Scope

A key is found only in its scope: the subject, the name of the endpoint and the key. Two callers with the same key
never see the response of the other. The default subject is the authenticated caller: its issuer, its tenant and its
subject. Thus a user in two tenants, or two issuers that give the same subject, do not share keys. An endpoint that an
anonymous caller can call needs a scope of its own:

<!-- sample: ../samples/lib/guides/idempotency.dart#scope -->
```dart
/// `POST /donations`. An anonymous caller can give money, so the key is in the scope of the client id.
const createDonation = Endpoint<IncomingTransfer>.post(
  '/donations',
  name: 'CreateDonation',
  incoming: RequestContract(name: 'IncomingDonation', read: _readTransfer, body: .required),
  authentication: .none,
  idempotency: Idempotency.optional(scope: IdempotencyScope.by(clientIdOf, name: 'client_id')),
  responses: {
    201: ResponseSpec.of(Transfer.contract, headers: {'location'}),
  },
);

/// Gives the id of the client from the header `X-Client-Id`.
String clientIdOf(RequestParts parts) => parts.headers['x-client-id']?.firstOrNull ?? '';
```

`App.build` fails if such an endpoint uses the default scope.

## Options

| Option | Default | What it does |
|---|---|---|
| `retention` | 24 hours | How long the engine keeps a response. After it, the key is new again |
| `header` | `idempotency-key` | The name of the header of the key |
| `scope` | `IdempotencyScope.bySubject()` | The subject part of the scope |
| `key` | The header | `IdempotencyKeySource.body('id')` reads the key from the body, for a webhook |
| `IdempotencyPolicy.lease` | 1 minute | How long a claim lasts if the process stops. It must be longer than the timeout |
| `IdempotencyPolicy.acceptBareToken` | `true` | Accept a key with no quotes |

A key is 16 to 255 printable ASCII characters. Use a UUID version 4 or a ULID.

| Store | Package | Notes |
|---|---|---|
| `PgIdempotencyStore` | `cadence_sql` | In the transaction of the request. Delete the old rows with `purge(now:, limit:)` in a scheduled job |
| `SqliteIdempotencyStore` | `cadence_sqlite` | In the transaction of the request, for one process. Delete the old rows with `purge` in a scheduled job |
| `DynamoIdempotencyStore` | `cadence_aws` | Rows expire with the TTL of DynamoDB. A request that lost its claim to a later request does not commit |
| `FakeIdempotencyStore` | `cadence_test` | In memory, for tests. `MkApp` gives one when an endpoint uses keys |

## Issues and statuses

| Issue | Status | When |
|---|---|---|
| `cadence.required` | 422 | The key is required, and the request has none. The pointer is the header |
| `cadence.too_small`, `cadence.too_large` | 422 | The key is too short or too long |
| `cadence.idempotency_key_reused` | 422 | The key was used with a different request. The client has a bug |
| `cadence.idempotency_in_progress` | 409 | A request with the key still runs. Send it again after `Retry-After` |

## Tests

`expectIdempotent` sends the request, a retry, a different request with the same key, and two requests at the same
time, and checks each rule:

<!-- sample: ../samples/test/idempotency_test.dart#test -->
```dart
void main() {
  late BankDeps deps;
  late MkApp<BankDeps> app;

  setUp(() {
    deps = (transfers: <Transfer>[]);
    app = MkApp(
      routes: bankRoutes,
      deps: deps,
      authenticator: MkAuthenticator.as('usr_ana'),
      work: FakeUnitOfWork(),
    );
  });

  MkRequest transfer(int amountCents) =>
      MkRequest.post('/transfers', data: {'to': 'acc_2', 'amountCents': amountCents});

  test('CreateTransfer follows each rule of idempotency keys', () async {
    await expectIdempotent(app, createTransfer, request: transfer(5000), mutated: transfer(9000));
  });

  test('a retry gets the first response, and the bank makes one transfer', () async {
    const key = '0f6c3a5e-7d1b-4c2a-9e8f-1a2b3c4d5e6f';
    final first = await app.send(transfer(5000).idempotencyKey(key));
    final again = await app.send(transfer(5000).idempotencyKey(key));
    expect(again, allOf(hasStatus(201), hasHeader('idempotent-replayed', ['true'])));
    expect(again.data, first.data);
    expect(deps.transfers, hasLength(1));
  });

  test('a transfer without a key gets 422 at the header', () async {
    final res = await app.send(transfer(5000));
    expect(res, allOf(hasProblem(status: 422), hasIssue(code: 'cadence.required', pointer: '/header/idempotency-key')));
  });

  test('the scope keeps the keys of two anonymous clients apart', () async {
    const key = '5d1e2f3a-4b5c-4d6e-8f70-81a2b3c4d5e6';
    MkRequest donate(String client) => MkRequest.post(
      '/donations',
      data: {'to': 'acc_9', 'amountCents': 1000},
    ).header('x-client-id', client).idempotencyKey(key);
    await app.send(donate('client-a'));
    await app.send(donate('client-a'));
    await app.send(donate('client-b'));
    expect(deps.transfers, hasLength(2));
  });
}
```

`FakeUnitOfWork` from `cadence_test` gives the unit of work that the keys need. To test a store of your own, run
`runIdempotencyStoreConformance` from `cadence_test` on it.

## Limits

- A replay does not record the effects again, because the handler does not run.
- The store keeps the Data of the response as JSON text. A replay reads it again with the contract of the status, so
  a timestamp, bytes and a decimal keep their types in CBOR. If the contract changed and does not read the stored
  Data, the replay sends it as it is, and the trace has the note `idempotency.replay_types`.
- The engine keeps only the status, the data, and the headers `location`, `etag`, `last-modified`, `api-version`,
  `content-location` and the headers of the response contract.
- A retry after the retention runs as a new request. A client must not retry for longer than the retention.
- A key from the body cannot be tested with `expectIdempotent`. Use `expectWebhookConvention` of `cadence_webhooks`.
