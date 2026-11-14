/// The path template of a route, for example `/products/:productId`.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// One segment of a [PathTemplate].
sealed class TemplateSegment {
  const TemplateSegment();

  /// The text of the segment, for example `orders` or `:orderId`. Each subclass gives it.
  @override
  // The declaration tells DCM that each subclass gives a text. It is not a new implementation.
  // ignore: avoid-unnecessary-overrides
  String toString();
}

/// A segment that must be equal to [text].
final class LiteralSegment extends TemplateSegment {
  /// Makes the segment for [text].
  const LiteralSegment(this.text);

  /// The text of the segment, for example `products`.
  final String text;

  @override
  String toString() => text;
}

/// A segment that gives the value of the parameter [name].
final class ParameterSegment extends TemplateSegment {
  /// Makes the segment for the parameter [name].
  const ParameterSegment(this.name);

  /// The name of the parameter, for example `productId`.
  final String name;

  @override
  String toString() => ':$name';
}

/// A path template, for example `/products/:productId`.
///
/// A template starts with `/`. Each segment is a literal text, or a parameter that starts with `:`. A parameter
/// matches one segment that is not empty. The match is exact:
///
/// * A trailing slash is a segment, so `/products/` does not match `/products`.
/// * An empty segment does not match a parameter, so `/products//lines` does not match `/products/:id/lines`.
/// * The match decodes each segment of the path, so `%2F` in a segment is a part of the value, and not a separator.
final class PathTemplate {
  const PathTemplate._(this.template, this.segments);

  static final _name = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

  /// Parses [template], for example `/products/:productId`.
  ///
  /// The result is a `Fail` with all the problems of the template. These problems are possible:
  ///
  /// * The template does not start with `/`.
  /// * A segment is empty, except in the template `/`.
  /// * A parameter name is not a Dart identifier.
  /// * Two parameters have the same name.
  /// * A literal segment has `%`, `?` or `#`. The match compares a literal with the decoded segment of the request.
  ///   Thus write a literal in its decoded form, for example `my docs`, not `my%20docs`.
  ///
  /// Each issue is `InvalidFormat` with the format `path_template`, and a `Because` hint that gives the reason.
  static Checked<PathTemplate> parse(String template) {
    final problems = <String>[];
    if (!template.startsWith('/')) problems.add('The template must start with "/".');
    final texts = template == '/' ? const <String>[] : template.substring(template.startsWith('/') ? 1 : 0).split('/');
    final segments = <TemplateSegment>[];
    final names = <String>{};
    for (final text in texts) {
      if (text.isEmpty) {
        problems.add('The template has an empty segment.');
      } else if (text.startsWith(':')) {
        final name = text.substring(1);
        if (!_name.hasMatch(name)) {
          problems.add('The parameter name "$name" is not a Dart identifier.');
        } else if (!names.add(name)) {
          problems.add('The parameter name "$name" occurs more than one time.');
        }
        segments.add(ParameterSegment(name));
      } else {
        if (text.contains(RegExp('[%?#]'))) {
          problems.add('The segment "$text" has "%", "?" or "#". Write the segment in its decoded form.');
        }
        segments.add(LiteralSegment(text));
      }
    }
    if (problems.isEmpty) return Pass(PathTemplate._(template, List.unmodifiable(segments)));
    final issues = [
      for (final problem in problems)
        Issue(
          const InvalidFormat(Format.pattern('path_template')),
          source: .internal,
          received: Recorded(template),
          hint: Because(problem),
        ),
    ];
    return Fail(Issues.of(issues.first, issues.skip(1)));
  }

  /// The template text, for example `/products/:productId`.
  final String template;

  /// The segments, in their sequence. The template `/` has no segments.
  final List<TemplateSegment> segments;

  /// The names of the parameters, in their sequence.
  List<String> get parameters => [
    for (final segment in segments)
      if (segment is ParameterSegment) segment.name,
  ];

  /// Matches [path], the encoded path of a request, for example `/products/prd_1`.
  ///
  /// If the path matches, returns the decoded value of each parameter. Otherwise returns `null`. A path with an
  /// escape that does not decode does not match. A segment with no escape is used as it is. This method does not
  /// throw.
  Map<String, String>? match(String path) {
    if (!path.startsWith('/')) return null;
    final texts = path == '/' ? const <String>[] : path.substring(1).split('/');
    if (texts.length != segments.length) return null;
    final values = <String, String>{};
    for (var i = 0; i < texts.length; i++) {
      final text = _decode(texts[i]);
      if (text == null) return null;
      // The loop keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      switch (segments[i]) {
        case LiteralSegment(text: final literal):
          if (text != literal) return null;
        case ParameterSegment(:final name):
          if (text.isEmpty) return null;
          values[name] = text;
      }
    }
    return values;
  }

  /// Decodes the escapes of [segment], or gives `null` if an escape does not decode. A segment with no escape is
  /// not changed, so a path with unicode characters that are not escaped also matches.
  static String? _decode(String segment) {
    if (!segment.contains('%')) return segment;
    try {
      return Uri.decodeComponent(segment);
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
  }

  @override
  String toString() => template;
}
