/// The interceptor that measures the duration of each request.
library;

import '../http/raw_response.dart';
import '../telemetry/metrics.dart';
import 'interceptor.dart';

/// Measures the duration of each request with a route, and gives it to the [export].
///
/// The metric is `http.server.request.duration`, a histogram in milliseconds. Its dimensions are:
///
/// - `method`: the method of the request, for example `GET`.
/// - `route`: the path template of the endpoint, for example `/products/:productId`. It is never the raw path.
/// - `status`: the status of the response, for example `200`.
/// - `version`: the API version of the request, for example `1`.
///
/// The app records this metric for each request to `Observability.metrics` also. Use the interceptor if you want
/// the duration of a part of the interceptors, or another export.
///
/// The duration starts when the interceptor runs, and stops when the rest of the request gives its response. Put
/// the interceptor first, so that the duration has the other interceptors.
///
/// ```dart
/// App.build(interceptors: [MetricsInterceptor(MetricExport.stdout())], ...);
/// ```
final class MetricsInterceptor<R> implements Interceptor<R> {
  /// Makes the interceptor that gives each measurement to the [export].
  const MetricsInterceptor(this.export);

  /// The name of the metric.
  static const duration = 'http.server.request.duration';

  /// The place that gets each measurement.
  final MetricExport export;

  @override
  Future<RawResponse> intercept(Exchange<R> exchange, Next<R> next) async {
    final watch = Stopwatch()..start();
    final response = await next(exchange);
    try {
      export.record(_durationOf(exchange, response, watch.elapsedMicroseconds / 1000));
    } on Object {
      // Drop the measurement. A metric must not change the response.
    }
    return response;
  }

  /// Gives the metric of the duration of the [exchange], in [milliseconds], with the status of the [response].
  Metric _durationOf(Exchange<R> exchange, RawResponse response, double milliseconds) => Metric(
    duration,
    .histogram,
    milliseconds,
    unit: 'ms',
    dimensions: {
      'method': exchange.request.method.value,
      'route': exchange.endpoint.path,
      'status': '${response.status}',
      'version': '${exchange.version}',
    },
  );
}
