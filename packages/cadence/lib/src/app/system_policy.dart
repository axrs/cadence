/// The limits and the checks of the SYSTEM phase, before the engine looks at the route.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The function that tells if the service is available. A `Fail` gives `503` with its issues.
///
/// Use it for maintenance or an overload: return `Fail` with `Unavailable(retryAfter: …)`. The function must be
/// quick, and it must not do I/O. The engine calls it for each request.
typedef AvailabilityCheck = Checked<void> Function();

/// The settings of the SYSTEM phase.
///
/// The checks occur in this sequence, before the engine finds the route:
///
/// 1. [isServiceAvailable]: if it gives `Fail`, the response is `503`.
/// 2. [maxUriLength]: if the path and the query are longer, the response is `414`.
/// 3. [maxHeaderBytes]: if the headers are larger, the response is `431`.
final class SystemPolicy {
  /// Makes the policy. The defaults come from the request limits of cadence.
  const SystemPolicy({this.isServiceAvailable, this.maxUriLength = 8 * 1024, this.maxHeaderBytes = 16 * 1024});

  /// Tells if the service is available, or `null` if the service is always available.
  final AvailabilityCheck? isServiceAvailable;

  /// The maximum length of the path and the query, in characters of their encoded form.
  final int maxUriLength;

  /// The maximum size of all headers, in bytes. `Headers.byteLength` gives the size.
  final int maxHeaderBytes;
}
