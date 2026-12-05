part of 'spans.dart';

/// A place that gets the spans of an app.
///
/// Implement this class to send the spans to a system of your choice, for example an OTLP collector. [record] must
/// not throw.
///
/// - [SpanExport.none] drops each span. This is the default of `Observability.spans`.
/// - [SpanExport.stdout] writes each span as one JSON object on one line.
/// - [SpanExport.composite] gives each span to each of its exports.
abstract interface class SpanExport {
  /// Drops each span.
  const factory SpanExport.none() = _NoSpans;

  /// Writes each span as one JSON object on one line, with [write]. The default writer is `print`.
  const factory SpanExport.stdout({LineWriter write}) = _LineSpans;

  /// Gives each span to each export in [exports], in sequence. An export that throws does not stop the next export.
  const factory SpanExport.composite(List<SpanExport> exports) = _CompositeSpans;

  /// Records the [span]. This method must not throw.
  void record(Span span);
}

final class _NoSpans implements SpanExport {
  const _NoSpans();

  @override
  void record(Span span) {}
}

final class _LineSpans implements SpanExport {
  const _LineSpans({this.write = print});

  final LineWriter write;

  @override
  void record(Span span) {
    try {
      write(jsonEncode(span.toData()));
    } on Object {
      // Drop the span. A span must not stop the request.
    }
  }
}

final class _CompositeSpans implements SpanExport {
  const _CompositeSpans(this.exports);

  final List<SpanExport> exports;

  @override
  void record(Span span) {
    for (final export in exports) {
      try {
        export.record(span);
      } on Object {
        // Drop the span for this export only.
      }
    }
  }
}
