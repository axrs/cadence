/// The interceptors of an app: code that runs around the engine for each request.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/raw_request.dart';
import '../http/raw_response.dart';
import '../trace/decision_trace.dart';

/// The request that an interceptor gets, with its route and the root dependencies.
///
/// Interceptors run after the engine finds the route, and before the engine makes the dependencies of the request.
/// Thus an interceptor sees the root [R], not a `D`. An interceptor can give a different root to the rest of the
/// request with [withRoot], for example the database of a tenant.
final class Exchange<R> {
  /// Makes the exchange.
  const Exchange({
    required this.request,
    required this.endpoint,
    required this.pathParameters,
    required this.root,
    required this.trace,
    this.version = const ApiVersion.major(1),
  });

  /// The request.
  final RawRequest request;

  /// The endpoint of the route that the engine found.
  final Endpoint<Object?> endpoint;

  /// The values of the parameters of the path template, decoded.
  final Map<String, String> pathParameters;

  /// The root dependencies. The engine makes the dependencies of the request from this root.
  final R root;

  /// The recorder of the trace. Use it to record a note.
  final TraceRecorder trace;

  /// The API version of the request. If the app has one version, this is the version `1`.
  final ApiVersion version;

  /// Gives this exchange with a different [root]. Give the result to `next`.
  Exchange<R> withRoot(R root) => Exchange(
    request: request,
    endpoint: endpoint,
    pathParameters: pathParameters,
    root: root,
    trace: trace,
    version: version,
  );
}

/// Runs the rest of the request: the next interceptor, or the engine after the last interceptor.
typedef Next<R> = Future<RawResponse> Function(Exchange<R> exchange);

/// Code that runs around the engine for each request with a route, for example a log or the choice of a tenant.
///
/// An interceptor calls `next` one time, and gives its response. It can change the response. If it does not call
/// `next`, its response is the answer, and the engine does not run the handler.
///
/// Do not throw from [intercept]. The safety net catches an exception, but it gives a `500`.
abstract interface class Interceptor<R> {
  /// Runs the interceptor for [exchange]. Call [next] to run the rest of the request.
  Future<RawResponse> intercept(Exchange<R> exchange, Next<R> next);
}
