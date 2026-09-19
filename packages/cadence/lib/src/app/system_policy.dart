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
/// 4. [knownMethods]: if the method is not in the set, the response is `501`.
///
/// Then the engine finds the routes of the path. `OPTIONS` gives `204` with `Allow`. If [allowTrace] is `false`,
/// `TRACE` gives `405`.
///
/// After the gates of the handler, the ACCEPT phase compares `Accept` with the codecs. If no codec agrees and
/// [strictAccept] is `true`, the response is `406`.
final class SystemPolicy {
  /// Makes the policy. The defaults come from the request limits of cadence.
  const SystemPolicy({
    this.isServiceAvailable,
    this.maxUriLength = 8 * 1024,
    this.maxHeaderBytes = 16 * 1024,
    this.knownMethods = standardMethods,
    this.allowTrace = false,
    this.maxBodyBytes = 1024 * 1024,
    this.strictAccept = false,
  });

  /// The methods that cadence knows: `GET`, `HEAD`, `POST`, `PUT`, `PATCH`, `DELETE`, `OPTIONS` and `TRACE`.
  static const standardMethods = {
    HttpMethod.get,
    HttpMethod.head,
    HttpMethod.post,
    HttpMethod.put,
    HttpMethod.patch,
    HttpMethod.delete,
    HttpMethod.options,
    HttpMethod.trace,
  };

  /// Tells if the service is available, or `null` if the service is always available.
  final AvailabilityCheck? isServiceAvailable;

  /// The maximum length of the path and the query, in characters of their encoded form.
  final int maxUriLength;

  /// The maximum size of all headers, in bytes. `Headers.byteLength` gives the size.
  final int maxHeaderBytes;

  /// The methods that the server knows. A different method gives `501`.
  final Set<HttpMethod> knownMethods;

  /// The maximum size of a request body, in bytes, for an endpoint with no `Endpoint.maxBodyBytes`. A larger body
  /// gives `413`. The default is 1 MB.
  final int maxBodyBytes;

  /// Whether a route can answer `TRACE`. If it is `false`, `TRACE` gives `405`, because `TRACE` can show the
  /// headers of a request to a script.
  final bool allowTrace;

  /// Whether a request that no codec can answer for its `Accept` header gets `406`.
  ///
  /// If it is `false`, the response uses the fallback codec. The default is `false`. The check occurs before
  /// `handle`, so a handler does not run for a `406`. A problem never gives `406`.
  final bool strictAccept;
}
