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
