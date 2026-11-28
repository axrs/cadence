/// The rule for a text value.
library;

import '../checked.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../schema.dart';
import 'rule_support.dart';

/// A rule for a `String`.
///
/// The rule applies the changes first: [trim], and then [lowerCase]. Then it examines the changed text. The length is
/// the number of Unicode code points, not the number of UTF-16 code units. The rule collects every issue.
///
/// ```dart
/// static const sku = TextRule(trim: true, minLength: 3, maxLength: 32, pattern: r'^[A-Z0-9-]+$', patternName: 'sku');
/// ```
final class TextRule extends Schema<String> {
  /// Makes a rule for a text.
  ///
  /// If you give a [pattern], also give a [patternName]. The `InvalidFormat` issue shows the name, not the pattern.
  const TextRule({
    this.trim = false,
    this.lowerCase = false,
    this.minLength,
    this.maxLength,
    this.pattern,
    this.patternName,
    this.description,
    this.examples = const [],
  }) : schemes = null,
       isUri = false,
       assert(pattern == null || patternName != null, 'Give a patternName with the pattern.');

  /// Makes a rule for an absolute URI.
  ///
  /// If [schemes] is not `null`, the scheme of the URI must be in [schemes]. Write the schemes in lower case.
  const TextRule.uri({this.schemes, this.maxLength, this.description, this.examples = const []})
    : isUri = true,
      trim = false,
      lowerCase = false,
      minLength = null,
      pattern = null,
      patternName = null;

  /// If `true`, the rule removes the white space at the start and at the end of the text.
  final bool trim;

  /// If `true`, the rule changes the text to lower case.
  final bool lowerCase;

  /// The minimum length, or `null` for no minimum.
  final int? minLength;

  /// The maximum length, or `null` for no maximum.
  final int? maxLength;

  /// A regular expression that the text must match, or `null`.
  ///
  /// The rule does not run the pattern on a text that is longer than [maxLength]. Give a [maxLength] with each
  /// pattern. Do not use nested quantifiers, for example `^(\w+\s?)+$`. The time of such a pattern grows
  /// exponentially with the length of the text, and a short text is sufficient to block the isolate.
  final String? pattern;

  /// The name of [pattern] in the `InvalidFormat` issue, for example `sku`.
  final String? patternName;

  /// For a URI rule, the permitted schemes. For a URI rule that permits all schemes and for a text rule, `null`.
  final Set<String>? schemes;

  /// A description for people, or `null`.
  final String? description;

  /// Examples of correct values.
  final List<String> examples;

  /// Whether this rule is a URI rule.
  final bool isUri;

  static final _compiled = <String, RegExp>{};

  @override
  Checked<String> check(ParseContext context, Object? data) {
    if (data is! String) return mismatch(.string, data);
    final text = _normalized(data);
    final issues = [..._lengthIssues(data, text), ..._patternIssues(data, text), if (isUri) ..._checkUri(text)];
    return passOrFail(issues, () => text);
  }

  /// Gives the [data] after [trim] and [lowerCase].
  String _normalized(String data) {
    final trimmed = trim ? data.trim() : data;
    return lowerCase ? trimmed.toLowerCase() : trimmed;
  }

  /// Gives the issues of [minLength] and [maxLength] for the [text]. The issues record the [data].
  List<Issue> _lengthIssues(String data, String text) {
    final length = text.runes.length;
    return [
      if (minLength case final min? when length < min)
        Issue(
          TooSmall(Bound(measure: .length, limit: min)),
          received: Recorded(data),
        ),
      if (maxLength case final max? when length > max)
        Issue(
          TooLarge(Bound(measure: .length, limit: max)),
          received: Recorded(data),
        ),
    ];
  }

  /// Gives an `InvalidFormat` issue if the [text] does not agree with the [pattern]. The issue records the [data].
  ///
  /// Do not run the pattern on a text that is too long. The time of a regular expression can grow faster than the
  /// length of the text, so `maxLength` must stop the text first.
  List<Issue> _patternIssues(String data, String text) {
    final length = text.runes.length;
    return [
      if (pattern case final source?
          when length <= (maxLength ?? length) && !_compiled.putIfAbsent(source, () => RegExp(source)).hasMatch(text))
        Issue(InvalidFormat(Format.pattern(patternName!)), received: Recorded(data)),
    ];
  }

  /// The characters that RFC 3986 does not allow in a URI: a control character, a space, and
  /// `< > " { } | \ ^` and the backtick.
  static final _notUri = RegExp(r'[\x00-\x20\x7F<>"{}|\\^`]');

  /// Returns the issues of [text] as an absolute URI.
  ///
  /// `Uri.tryParse` encodes a character that is not valid, and does not refuse it. Thus the rule refuses each such
  /// character first. Else a value with CR and LF can go into a header.
  Iterable<Issue> _checkUri(String text) sync* {
    final uri = _notUri.hasMatch(text) ? null : Uri.tryParse(text);
    final hasHost = uri != null && (uri.host.isNotEmpty || !const {'http', 'https'}.contains(uri.scheme));
    if (uri == null || !uri.hasScheme || !hasHost) {
      yield Issue(const InvalidFormat(.uri), received: Recorded(text));
    } else if (schemes case final allowed? when !allowed.contains(uri.scheme)) {
      yield Issue(
        const InvalidFormat(.uri),
        received: Recorded(text),
        hint: AllowedValues([...allowed]..sort()),
      );
    }
  }

  @override
  SchemaDescription describe() => .new(
    'string',
    constraints: withoutNulls({
      'trim': trim,
      'lowerCase': lowerCase,
      'minLength': minLength,
      'maxLength': maxLength,
      'pattern': pattern,
      'patternName': patternName,
      if (isUri) 'format': 'uri',
      if (schemes case final allowed?) 'schemes': [...allowed]..sort(),
    }),
    description: description,
    examples: examples,
  );
}
