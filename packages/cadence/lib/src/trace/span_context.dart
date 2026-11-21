/// The ids of a span: its trace id and its span id, in the form of W3C Trace Context.
library;

import 'dart:math';

/// The trace id and the span id of one span, and the `tracestate` of the trace.
///
/// The engine makes one for each request when the request starts. The outbox and the job store keep it as a
/// `traceparent` text, so that the span of a later delivery or job can link to the span of the request.
///
/// A handler gets the context of its server span in `ctx.trace`. Use [child] and [headers] to send the trace to
/// another system.
final class SpanContext {
  /// Makes the context of the span [spanId] in the trace [traceId].
  ///
  /// The [tracestate] is the W3C `tracestate` text of the trace, or `null`. This constructor does not check it.
  /// Use [parse] or [tracestateOf] to check a text from a request.
  const SpanContext(this.traceId, this.spanId, {this.tracestate});

  /// Makes the context of a new span in the trace [traceId]. See [traceIdOf] for the trace id.
  factory SpanContext.of(String? traceId, {String? tracestate}) =>
      SpanContext(traceIdOf(traceId), newSpanId(), tracestate: tracestate);

  /// The trace id: 32 hexadecimal digits.
  final String traceId;

  /// The span id: 16 hexadecimal digits.
  final String spanId;

  /// The W3C `tracestate` text of the trace, or `null`. It holds the data of the vendors of the trace.
  ///
  /// cadence does not change it. It sends the text of the caller to the next system.
  final String? tracestate;

  /// The context as a W3C `traceparent` text, for example `00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01`.
  String get traceparent => '00-$traceId-$spanId-01';

  /// Makes the context of a new child span: the same trace id and [tracestate], and a new span id.
  ///
  /// Use the child for a call to another system. The span of the call is then a child of this span.
  SpanContext child() => SpanContext(traceId, newSpanId(), tracestate: tracestate);

  /// The W3C headers of this span, for a call to another system: `traceparent`, and `tracestate` if the trace has
  /// it.
  ///
  /// The headers are plain text pairs, so that each HTTP client can send them. Use the headers of a [child], not
  /// the headers of the server span.
  Map<String, String> get headers => {'traceparent': traceparent, 'tracestate': ?tracestate};

  /// Reads a W3C `traceparent` text. If the text is `null` or not correct, returns `null`.
  ///
  /// The version `ff` is not correct. The version `00` has exactly four fields. A higher version can have more
  /// fields after a `-`: this method reads only the first four fields, as the W3C specification tells.
  ///
  /// The result has the [tracestate] if [tracestateOf] accepts it. A `tracestate` without a correct `traceparent`
  /// does not apply, as the W3C specification tells.
  static SpanContext? parse(String? traceparent, {String? tracestate}) {
    final match = traceparent == null ? null : _traceparent.firstMatch(traceparent.trim());
    if (match == null || match[2] == '0' * 32 || match[3] == '0' * 16) return null;
    if (match[1] == 'ff' || (match[1] == '00' && match[4] != null)) return null;
    return SpanContext(match[2]!, match[3]!, tracestate: tracestateOf(tracestate));
  }

  /// Returns the W3C `tracestate` text of [tracestate] without the spaces at the two ends, or `null`.
  ///
  /// The result is `null` if one of these conditions is true:
  ///
  /// - The text is `null` or empty.
  /// - The text is longer than 512 characters.
  /// - The text has a character that is not a visible ASCII character or a space.
  ///
  /// This method does not read the entries of the list. The next system reads them.
  static String? tracestateOf(String? tracestate) {
    final text = tracestate?.trim();
    if (text == null || text.isEmpty || text.length > maxTracestate) return null;
    return _tracestate.hasMatch(text) ? text : null;
  }

  /// The maximum length of a `tracestate` text that cadence keeps: 512 characters, as the W3C specification tells.
  static const maxTracestate = 512;

  /// Returns the W3C trace id of [traceId]:
  ///
  /// - A W3C trace id (32 hexadecimal digits, not all zero) stays the same.
  /// - An X-Ray trace id, for example `Root=1-5759e988-bd862e3fe1be46a994272793`, gives its 32 digits.
  /// - Another text, or `null`, gives a new trace id.
  static String traceIdOf(String? traceId) {
    if (traceId == null) return newTraceId();
    final text = traceId.toLowerCase();
    if (_w3c.hasMatch(text) && text != '0' * 32) return text;
    if (_xray.firstMatch(text) case final match?) return '${match[1] ?? ''}${match[2] ?? ''}';
    return newTraceId();
  }

  /// Returns a new random span id: 16 hexadecimal digits.
  static String newSpanId() => _hex(8);

  /// Returns a new random trace id: 32 hexadecimal digits.
  static String newTraceId() => _hex(16);

  static final _w3c = RegExp(r'^[0-9a-f]{32}$');
  static final _xray = RegExp(r'(?:^|root=)1-([0-9a-f]{8})-([0-9a-f]{24})(?:;|$)');
  static final _traceparent = RegExp(r'^([0-9a-f]{2})-([0-9a-f]{32})-([0-9a-f]{16})-[0-9a-f]{2}(-.*)?$');
  static final _tracestate = RegExp(r'^[\x20-\x7e]+$');
  static final _random = Random.secure();

  static String _hex(int bytes) =>
      [for (var i = 0; i < bytes; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();

  @override
  bool operator ==(Object other) =>
      other is SpanContext && other.traceId == traceId && other.spanId == spanId && other.tracestate == tracestate;

  @override
  int get hashCode => Object.hash(traceId, spanId, tracestate);

  @override
  String toString() => traceparent;
}
