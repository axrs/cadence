/// The export of spans to an OpenTelemetry collector, over OTLP/HTTP with JSON.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// Sends one OTLP request: a `POST` of [body] to [url] with [headers]. Gives the HTTP status of the response.
///
/// The default sender uses `HttpClient` from `dart:io`. A test can give a sender that keeps each request.
typedef OtlpSend = Future<int> Function(Uri url, Map<String, String> headers, List<int> body);

/// A `SpanExport` that sends the spans to an OpenTelemetry collector, over OTLP/HTTP with JSON.
///
/// The export keeps each span in a queue. When the queue has [batch] spans, the export sends them. Call [flush] to
/// send the spans in the queue, for example before a Lambda invocation ends.
///
/// The export never throws, and a span never stops a request:
///
/// - If the queue has [maxQueue] spans, the export drops the next span.
/// - If the collector does not give a `2xx` status, the export drops the batch.
///
/// [dropped] counts the spans that the export dropped.
final class OtlpSpanExport implements SpanExport {
  /// Makes the export to the collector at [endpoint], for example `http://localhost:4318`.
  ///
  /// If the path of [endpoint] does not end with `/v1/traces`, the export adds it.
  ///
  /// - [headers]: the headers of each request, for example an API key of the collector.
  /// - [serviceName]: the value of the resource attribute `service.name`.
  /// - [resource]: more resource attributes, for example `{'deployment.environment': 'staging'}`.
  /// - [timeout]: the maximum time of one request to the collector.
  OtlpSpanExport(
    Uri endpoint, {
    this.headers = const {},
    this.serviceName = 'cadence',
    this.resource = const {},
    this.batch = 64,
    this.maxQueue = 2048,
    this.timeout = const Duration(seconds: 10),
    OtlpSend? send,
  }) : url = tracesUri(endpoint),
       _send = send ?? _httpSend(timeout);

  /// The URL of the traces of the collector.
  final Uri url;

  /// The headers of each request.
  final Map<String, String> headers;

  /// The value of the resource attribute `service.name`.
  final String serviceName;

  /// The other resource attributes.
  final Map<String, Object> resource;

  /// The number of spans in one request. When the queue has this number of spans, the export sends them.
  final int batch;

  /// The maximum number of spans in the queue.
  final int maxQueue;

  /// The maximum time of one request to the collector.
  final Duration timeout;

  final OtlpSend _send;
  final _queue = <Span>[];
  Future<void> _last = Future.value();
  var _dropped = 0;

  /// The number of spans that the export dropped.
  int get dropped => _dropped;

  /// The number of spans in the queue.
  int get pending => _queue.length;

  @override
  void record(Span span) {
    if (_queue.length >= maxQueue) {
      _dropped++;
      return;
    }
    _queue.add(span);
    if (_queue.length >= batch) unawaited(flush());
  }

  /// Sends each span in the queue to the collector, in batches of [batch] spans.
  ///
  /// The export sends one flush after the other. If a batch fails, the export drops it and sends the next batch. The
  /// result is `Fail` with `UpstreamFailed` or `UpstreamTimedOut` for each failed batch. This method does not throw.
  Future<Checked<void>> flush() {
    final result = _last.then((_) => _sendQueue());
    _last = result;
    return result;
  }

  Future<Checked<void>> _sendQueue() async {
    final issues = <Issue>[];
    while (_queue.isNotEmpty) {
      final count = _queue.length < batch ? _queue.length : batch;
      final spans = _queue.sublist(0, count);
      _queue.removeRange(0, count);
      if (await _sendBatch(spans) case final issue?) {
        _dropped += spans.length;
        issues.add(issue);
      }
    }
    return switch (Issues.tryOf(issues)) {
      final found? => Fail(found),
      null => Checked.ok,
    };
  }

  /// Sends one batch. Gives `null` if the collector accepted it, or else the issue.
  Future<Issue?> _sendBatch(List<Span> spans) async {
    try {
      final body = utf8.encode(
        jsonEncode(otlpTraces(spans, serviceName: serviceName, resource: resource)),
      );
      final status = await _send(url, {...headers, 'content-type': 'application/json'}, body).timeout(timeout);
      if (StatusClass.of(status) == .success) return null;
      return Issue(UpstreamFailed('otlp', upstreamStatus: status));
    } on TimeoutException {
      return Issue(const UpstreamTimedOut('otlp'));
    } on Object catch (error) {
      return Issue(UpstreamFailed('otlp', cause: error));
    }
  }

  /// The old name of [tracesUri].
  @Deprecated('Use tracesUri. This name goes away in a later version.')
  static Uri tracesUrl(Uri endpoint) => tracesUri(endpoint);

  /// Gives the URL of the traces of the collector at [endpoint]. Adds `/v1/traces` if the path does not end with it.
  static Uri tracesUri(Uri endpoint) {
    if (endpoint.path.endsWith('/v1/traces')) return endpoint;
    final base = endpoint.path.endsWith('/') ? endpoint.path.substring(0, endpoint.path.length - 1) : endpoint.path;
    return endpoint.replace(path: '$base/v1/traces');
  }

  static OtlpSend _httpSend(Duration timeout) => (url, headers, body) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.postUrl(url);
      headers.forEach(request.headers.set);
      request.contentLength = body.length;
      request.add(body);
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    } finally {
      client.close(force: true);
    }
  };

  @override
  String toString() => 'OtlpSpanExport($url)';
}

/// Gives the OTLP/JSON body of a request that sends the [spans].
///
/// The body has one resource with the attribute `service.name` set to [serviceName], and the attributes in
/// [resource]. It has one scope with the name `cadence`. The times are in nanoseconds since the epoch, as text. A span
/// with an error has the status code `2` (`STATUS_CODE_ERROR`).
Map<String, Object?> otlpTraces(
  List<Span> spans, {
  String serviceName = 'cadence',
  Map<String, Object> resource = const {},
}) => {
  'resourceSpans': [
    {
      'resource': {
        'attributes': _attributes({'service.name': serviceName, ...resource}),
      },
      'scopeSpans': [
        {
          'scope': {'name': 'cadence'},
          'spans': [for (final span in spans) _span(span)],
        },
      ],
    },
  ],
};

Map<String, Object?> _span(Span span) => {
  'traceId': span.traceId,
  'spanId': span.spanId,
  'parentSpanId': ?span.parentSpanId,
  'name': span.name,
  'kind': _kinds[span.kind],
  'startTimeUnixNano': _nanos(span.start),
  'endTimeUnixNano': _nanos(span.end),
  if (span.attributes.isNotEmpty) 'attributes': _attributes(span.attributes),
  if (span.events.isNotEmpty) 'events': [for (final event in span.events) _event(event)],
  if (span.links.isNotEmpty)
    'links': [
      for (final link in span.links) {'traceId': link.traceId, 'spanId': link.spanId},
    ],
  if (span.error) 'status': {'code': 2},
};

/// Gives the OTLP JSON of one [event] of a span.
Map<String, Object?> _event(SpanEvent event) => {
  'timeUnixNano': _nanos(event.at),
  'name': event.name,
  if (event.attributes.isNotEmpty) 'attributes': _attributes(event.attributes),
};

/// The `SpanKind` numbers of OTLP.
const _kinds = {
  SpanKind.internal: 1,
  SpanKind.server: 2,
  SpanKind.client: 3,
  SpanKind.producer: 4,
  SpanKind.consumer: 5,
};

String _nanos(DateTime time) => '${time.microsecondsSinceEpoch * 1000}';

List<Map<String, Object?>> _attributes(Map<String, Object> attributes) => [
  for (final MapEntry(:key, :value) in attributes.entries) {'key': key, 'value': _value(value)},
];

/// Gives the `AnyValue` of OTLP for [value]. An `int` is text, because JSON numbers lose the precision of 64 bits.
Map<String, Object?> _value(Object value) => switch (value) {
  bool() => {'boolValue': value},
  int() => {'intValue': '$value'},
  double() => {'doubleValue': value},
  Iterable<Object?>() => {
    'arrayValue': {
      'values': [
        for (final item in value)
          if (item != null) _value(item),
      ],
    },
  },
  _ => {'stringValue': '$value'},
};
