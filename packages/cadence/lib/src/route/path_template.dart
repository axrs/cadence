/// The path template of a route, for example `/products/:productId`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'request_path.dart';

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
    final texts = template == '/' ? const <String>[] : template.substring(template.startsWith('/') ? 1 : 0).split('/');
    final names = <String>{};
    final problems = [
      if (!template.startsWith('/')) 'The template must start with "/".',
      for (final text in texts) ?_problemOf(text, names),
    ];
    if (problems.isNotEmpty) return Fail(_issuesOf(template, problems));
    final segments = <TemplateSegment>[
      for (final text in texts) text.startsWith(':') ? ParameterSegment(text.substring(1)) : LiteralSegment(text),
    ];
    return Pass(PathTemplate._(template, List.unmodifiable(segments)));
  }

  /// Gives the problem of one segment [text], or `null`. The [names] of the parameters before it find a name that
  /// occurs two times.
  static String? _problemOf(String text, Set<String> names) {
    if (text.isEmpty) return 'The template has an empty segment.';
    if (text.startsWith(':')) {
      final name = text.substring(1);
      if (!_name.hasMatch(name)) return 'The parameter name "$name" is not a Dart identifier.';
      return names.add(name) ? null : 'The parameter name "$name" occurs more than one time.';
    }
    if (text.contains(RegExp('[%?#]'))) {
      return 'The segment "$text" has "%", "?" or "#". Write the segment in its decoded form.';
    }
    return null;
  }

  /// Gives an issue for each of the [problems] of the [template].
  static Issues _issuesOf(String template, List<String> problems) {
    final issues = [
      for (final problem in problems)
        Issue(
          const InvalidFormat(Format.pattern('path_template')),
          source: .internal,
          received: Recorded(template),
          hint: Because(problem),
        ),
    ];
    return Issues.of(issues.first, rest: issues.skip(1));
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
  Map<String, String>? match(String path) => switch (RequestPath.tryParse(path)) {
    final parsed? => matchPath(parsed),
    null => null,
  };

  /// Matches [path], a path that `RequestPath.tryParse` split and decoded, with the rules of [match].
  ///
  /// Use this method to match one path with many templates. The path is split and decoded only one time.
  Map<String, String>? matchPath(RequestPath path) {
    if (path.segments.length != segments.length) return null;
    final values = <String, String>{};
    for (final (index, text) in path.segments.indexed) {
      if (text == null) return null;
      // The lengths are equal, so the index is in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      switch (segments[index]) {
        case LiteralSegment(text: final literal):
          if (text != literal) return null;
        case ParameterSegment(:final name):
          if (text.isEmpty) return null;
          values[name] = text;
      }
    }
    return values;
  }

  @override
  String toString() => template;
}
