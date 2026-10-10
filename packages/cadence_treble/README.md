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
