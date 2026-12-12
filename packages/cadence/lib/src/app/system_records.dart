part of 'app.dart';

/// The steps of the SYSTEM and REQUEST phases of [App]: the trace, the logs and the checks before the route.
/// Gives the metric of the [settled] effect with the [outcome].
Metric _effectMetric(SettledEffect settled, String outcome) {
  final type = switch (settled.effect) {
    Analytics(:final event) => '${event.runtimeType}',
    final effect => '${effect.runtimeType}',
  };
  final mode = settled.eager ? 'eager' : (settled.delivery?.name ?? 'none');
  return StandardMetrics.effect(type: type, mode: mode, outcome: outcome);
}

/// The steps of the SYSTEM phase that keep the trace and record the spans, the metrics and the deprecations.
extension _RecordSteps<R, D> on App<R, D> {
  /// Gives [result] with one more step after the response: the app keeps the trace in `Observability.traces`.
  ///
  /// If the policy has no store, or if its rules do not keep the trace, gives [result]. If the trace is not JSON or
  /// the store fails, the app drops the trace. This method does not throw.
  Handled _keepTrace(RawRequest request, Handled result) {
    final TracePolicy(:store, :keep) = observability.traces;
    if (store == null || keep == null || !_keeps(keep, request, result)) return result;
    final after = result.afterResponse;
    return _withAfterResponse(result, () async {
      if (after != null) await after();
      await _saveTrace(store, result.trace);
    });
  }

  /// Whether the rules of [keep] keep the trace of [result]. If the rules throw, the app does not keep the trace.
  static bool _keeps(TraceSampling keep, RawRequest request, Handled result) {
    try {
      return keep.keeps(result.trace, request);
    } on Object {
      return false;
    }
  }

  /// Saves the [trace] in the [store], with the redaction of the app. A trace store must not stop the work after
  /// the response, so a failure drops the trace.
  Future<void> _saveTrace(TraceStore store, DecisionTrace trace) async {
    try {
      if (StoredTrace.of(trace, redaction: observability.redaction) case Pass(:final value)) await store.save(value);
    } on Object {
      // Drop the trace.
    }
  }

  /// Gives the standard metrics of [result] to `Observability.metrics`, and its spans to `Observability.spans`.
  /// Returns [result].
  ///
  /// If [result] has work after the response, the returned result measures each delivery of an effect after that
  /// work. A method that is not in `SystemPolicy.knownMethods` is `_OTHER` in each metric and span. This method does
  /// not throw. If the export throws, the app drops the measurement.
  Handled _measure(RawRequest request, Handled result) {
    // A client can send any method. A method that the app does not know is `_OTHER` in the metrics and the spans, as
    // the semantic conventions of OpenTelemetry say. Else each new method makes a new metric and a new span name.
    final method = system.knownMethods.contains(request.method) ? request.method.value : StandardMetrics.otherMethod;
    _recordSpans(result.trace, method);
    _recordMetrics(result, method);
    final after = result.afterResponse;
    if (after == null || result.effects.isEmpty) return result;
    return _withAfterResponse(result, () async {
      await after();
      for (final settled in result.effects) {
        if (settled.status case .delivered || .failed) _recordMetric(_effectMetric(settled, settled.status.name));
      }
    });
  }

  /// Gives the spans of the [trace] to `Observability.spans`. A span must not change the response, so a failure
  /// drops the spans.
  void _recordSpans(DecisionTrace trace, String method) {
    try {
      final spans = observability.spans;
      for (final span in requestSpans(trace, method, namespace: namespace)) {
        spans.record(span);
      }
    } on Object {
      // Drop the spans.
    }
  }

  /// Gives the standard metrics of the request and of each effect of [result] to `Observability.metrics`.
  void _recordMetrics(Handled result, String method) {
    try {
      StandardMetrics.ofRequest(result.trace, method, namespace: namespace).forEach(_recordMetric);
      for (final settled in result.effects) {
        _recordMetric(_effectMetric(settled, settled.status == .discarded ? 'dropped' : 'recorded'));
      }
    } on Object {
      // Drop the measurements. A metric must not change the response.
    }
  }

  /// Gives the [metric] to `Observability.metrics`. A metric must not change the response, so a failure drops it.
  void _recordMetric(Metric metric) {
    try {
      observability.metrics.record(metric);
    } on Object {
      // Drop the measurement.
    }
  }

  /// Reads the span of the caller from the W3C `traceparent` header of [request], or gives `null`.
  ///
  /// The header wins over the trace id of the adapter, for example the X-Ray id on AWS Lambda. Thus the server span
  /// joins the trace of the caller. A header that is not correct gives `null`.
  ///
  /// The result keeps the `tracestate` header of [request], if the header is correct.
  SpanContext? _parentSpan(RawRequest request) {
    try {
      return SpanContext.tryParse(request.header('traceparent'), tracestate: request.header('tracestate'));
    } on Object {
      // The safety net cannot see this step. Use the trace id of the adapter.
      return null;
    }
  }

  /// Gives [request] with the request id of its header `X-Request-Id`, if [SystemPolicy.trustRequestIdHeader] is
  /// `true` and the id agrees with [SystemPolicy.requestIdPattern]. Otherwise gives [request].
  RawRequest _withRequestId(RawRequest request) {
    if (!system.trustRequestIdHeader) return request;
    try {
      final id = request.header('x-request-id')?.trim();
      if (id == null || !SystemPolicy.requestIdPattern.hasMatch(id) || id == request.meta.requestId) return request;
      return request.copyWith(meta: request.meta.withRequestId(id));
    } on Object {
      // The safety net cannot see this step. Keep the request as it is.
      return request;
    }
  }

  /// Adds the version headers of [versions] to [headers].
  ///
  /// - If the engine found the version of the request, the header [VersionPolicy.echoHeader] gives it. The note
  ///   `version` of the [trace] has the version.
  /// - Each name of [VersionPolicy.varyHeaders] is in `Vary`, also for a problem. A cache must keep a different
  ///   response for each version.
  Headers _versionHeaders(Headers headers, DecisionTrace trace) {
    var result = headers;
    if (versions.echoHeader case final name?) {
      for (final step in trace.steps) {
        if (step case NoteRecorded(key: 'version', value: {'version': final String version})) {
          result = result.set(name, version);
        }
      }
    }
    return _addVary(result, versions.varyHeaders);
  }

  /// Records the note `deprecated_used` for each deprecated field in [parts], and for the [version] if it is
  /// deprecated. Each note has the name of the [endpoint].
  void _noteDeprecations(
    Endpoint<Object?> endpoint,
    TraceRecorder trace,
    RequestParts parts, {
    required ApiVersion version,
  }) {
    final description = _deprecatable.putIfAbsent(endpoint.name, () {
      final described = endpoint.incoming.describe();
      return hasDeprecatedField(described) ? described : null;
    });
    final uses = [
      if (versions.infoOf(version) case VersionInfo(:final deprecated?, :final sunset, :final migrationGuide))
        DeprecatedUse(version: version, since: deprecated, sunset: sunset, link: migrationGuide),
      if (description != null) ...deprecatedFields(description, parts),
    ];
    for (final use in uses) {
      trace.note('deprecated_used', {'endpoint': endpoint.name, ...use.toData()});
    }
  }

  /// The deprecated uses of a request: its version, if the version is deprecated, and each deprecated field in the
  /// notes `deprecated_used` of the [trace].
  ///
  /// A retired version is also a use. Thus its `410` has the `Sunset` and the `Link` to the migration guide.
  List<DeprecatedUse> _deprecatedUses(DecisionTrace trace) => [for (final step in trace.steps) ..._usesOf(step)];

  /// Gives the deprecated uses of one [step] of a trace: a retired version, a deprecated version, or a deprecated
  /// field.
  List<DeprecatedUse> _usesOf(TraceStep step) => switch (step) {
    NodeVisited(node: Node.resolveVersion, :final issues?) => [
      for (final issue in issues)
        if (issue.kind case VersionRetired(:final version))
          if (versions.infoOf(version) case final info?) _versionUse(info, version: version),
    ],
    NoteRecorded(key: 'version', value: {'version': final String text}) => [
      for (final info in versions.versions)
        if ('${info.version}' == text && info.deprecated != null) _versionUse(info, version: info.version),
    ],
    NoteRecorded(key: 'deprecated_used', value: {'field': final String field} && final data) => [
      DeprecatedUse(field: field, since: tryParseIsoDate(data['since']), sunset: tryParseIsoDate(data['sunset'])),
    ],
    // The loop reads only some notes of the trace. Each other step has no use.
    // ignore: avoid-wildcard-cases-with-sealed-classes
    _ => const [],
  };

  /// Gives the use of the [version] with its [info]. A retired version with no deprecation date uses its sunset.
  static DeprecatedUse _versionUse(VersionInfo info, {required ApiVersion version}) => DeprecatedUse(
    version: version,
    since: info.deprecated ?? info.sunset,
    sunset: info.sunset,
    link: info.migrationGuide,
  );
}
