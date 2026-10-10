# cadence_treble

The optional bridge between cadence and the [treble](https://pub.dev/packages/treble) HTTP client. No other cadence
package depends on treble.

Status: **pre-release**.

```dart
import 'package:cadence/cadence.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:treble/treble.dart' as treble;

final treble.Headers headers = request.headers.toTreble();
final Headers back = headers.toCadence();
```

| cadence | treble |
|---|---|
| `Headers` | `Headers` |
| `HttpMethod` | `HttpMethod` (also `TRACE`, `CONNECT` and `QUERY`, with no constant) |
| `StatusClass` | `StatusClass` |
| `EncodedBody` | `EncodedBody` (the same bytes or stream, not a copy) |

A typed call sends an incoming value to an `Endpoint` and reads the response with its contracts:

```dart
final client = CadenceClient(api: treble.Api(base: Uri.parse('https://shop.example'), wire: wire));
final result = await getProduct.call(client, IncomingGetProduct(productId: 'prd_1', include: const {}));
switch (result) {
  case treble.Ok(value: Answered(:final OutgoingProduct body)):
    show(body);
  case treble.Ok(value: ProblemResponse(:final issues)):
    showIssues(issues);
  case treble.Ok(value: NoBody()):
    break;
  case treble.Err(:final failure):
    offline(failure);
}
```

The client gives each issue its typed kind, sends an idempotency key for each idempotent endpoint, and retries
when a repeat is safe:

```dart
final client = CadenceClient(
  api: api,
  issues: IssueCatalog.standard().withDomain([SkuTaken.info]),
  retry: const ClientRetry.standard(maxAttempts: 3),
  onUnauthorized: () => auth.refresh(),
);
```

In a handler, `ctx.timeouts()` ends a call before the deadline of the request:

```dart
final rates = await api.get('/rates', timeouts: ctx.timeouts()).checked(service: 'rates');
```

In a test, `package:cadence_treble/testing.dart` runs the client against the real handlers, or gives `MkWire`
answers that the server can give:

```dart
final client = CadenceClient(api: treble.Api(base: Uri.parse('https://shop.test'), wire: mkApp.wire));
wire.next(CadenceAnswer.problem(409, [Issue(SkuTaken('ABC-1'), at: IssuePath.body / 'sku')]));
```

An outbound call gives a `Checked`, with one issue for a failure:

```dart
final Checked<Product> product = await api.get('/products/$id').json(readProduct).checked(service: 'catalog');
```

| treble failure | cadence issue | Status |
|---|---|---|
| `TimeoutFailure` | `UpstreamTimedOut` | 504 |
| `CancelledFailure` | `DeadlineExceeded` | 504 |
| `ConnectionFailure`, `InsecureRequestFailure` | `UpstreamFailed` | 502 |
| `StatusFailure` | `UpstreamFailed` with the upstream status | 502 |
| `DecodeFailure` | `ContractViolation`, direction `upstream` | 502 |
| any other | `Unexpected` | 500 |
