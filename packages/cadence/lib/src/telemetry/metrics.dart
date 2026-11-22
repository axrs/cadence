/// The metrics of an app: one measurement, and the exports that get it.
library;

import 'dart:convert';

import 'logger.dart';

/// The type of a metric.
enum MetricKind {
  /// A count that only goes up, for example the number of issues.
  counter,

  /// A value at one time, for example the number of pending outbox entries.
  gauge,

  /// A distribution of values, for example the duration of each request.
  histogram,
}

/// One measurement of a metric, with its dimensions.
///
/// Each dimension must have a bounded set of values: a route template, an endpoint name, an issue code, a version
/// or an outcome. Do not use a raw path or an id as a dimension. Do not use a
/// subject, a tenant or a value of a request.
final class Metric {
  /// Makes the measurement [value] of the metric [name].
  const Metric(this.name, this.kind, this.value, {this.dimensions = const {}, this.unit});

  /// The name, for example `http.server.request.duration`.
  final String name;

  /// The type of the metric.
  final MetricKind kind;

  /// The value. For a counter, it is the increase.
  final num value;

  /// The dimensions, for example `{'route': '/products/:productId', 'status': '200'}`.
  final Map<String, String> dimensions;

  /// The unit, for example `ms`, or `null`.
  final String? unit;

  /// The Data of the measurement.
  Map<String, Object?> toData() => {
    'metric': name,
    'kind': kind.name,
    'value': value,
    'unit': ?unit,
    'dimensions': dimensions,
  };

  @override
  String toString() => 'Metric($name ${kind.name} $value${unit ?? ''} $dimensions)';
}

/// A place that gets the metrics of an app.
///
/// Implement this class to send the metrics to a system of your choice. [record] must not throw. Each export of
/// cadence catches an error of its writer and drops the measurement.
///
/// - [MetricExport.none] drops each measurement.
/// - [MetricExport.stdout] writes each measurement as one JSON object on one line.
/// - [MetricExport.composite] gives each measurement to each of its exports.
abstract class MetricExport {
  /// Lets a subclass have a `const` constructor.
  const MetricExport();

  /// Drops each measurement.
  const factory MetricExport.none() = _NoExport;

  /// Writes each measurement as one JSON object on one line, with [write]. The default writer is `print`.
  const factory MetricExport.stdout({LineWriter write}) = _LineExport;

  /// Gives each measurement to each export in [exports], in sequence. An export that throws does not stop the
  /// next export.
  const factory MetricExport.composite(List<MetricExport> exports) = _CompositeExport;

  /// Records the [metric]. This method must not throw.
  void record(Metric metric);
}

final class _NoExport extends MetricExport {
  const _NoExport();

  @override
  void record(Metric metric) {}
}

final class _LineExport extends MetricExport {
  const _LineExport({this.write = print});

  final LineWriter write;

  @override
  void record(Metric metric) {
    try {
      write(jsonEncode(metric.toData()));
    } on Object {
      // Drop the measurement. A metric must not stop the request.
    }
  }
}

final class _CompositeExport extends MetricExport {
  const _CompositeExport(this.exports);

  final List<MetricExport> exports;

  @override
  void record(Metric metric) {
    for (final export in exports) {
      try {
        export.record(metric);
      } on Object {
        // Drop the measurement for this export only.
      }
    }
  }
}
