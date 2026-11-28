/// The rule for a map with text keys.
library;

import '../checked.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issue_path.dart';
import '../issues.dart';
import '../schema.dart';
import 'rule_support.dart';

/// A rule for a map whose keys obey [key] and whose values obey [value].
///
/// The rule parses each key and each value, also after an issue. It stops after the `maxIssues` of the policy. If
/// the map has more keys than the `maxKeysPerObject` of the policy, the rule gives `TooLarge` and parses nothing.
///
/// Each issue has the key at the end of its path, for example `/metadata/Campaign`. An issue of a key also has the param `key: true`, so that a client can show the key
/// and not the value.
///
/// ```dart
/// static const metadata = MapOf(TextRule(maxLength: 500), maxKeys: 20, key: TextRule(pattern: r'^[a-z_]+$'));
/// ```
final class MapOf<V> extends Schema<Map<String, V>> {
  /// Makes a rule for a map with values that obey [value].
  ///
  /// If you give [key], each key must obey it, and the result has the parsed keys. [maxKeys] is the maximum number
  /// of keys.
  const MapOf(this.value, {this.key, this.maxKeys, this.description});

  /// The rule of each value.
  final Schema<V> value;

  /// The rule of each key, or `null` if all texts are correct keys.
  final Schema<String>? key;

  /// The maximum number of keys, or `null` for no maximum.
  final int? maxKeys;

  /// A description for people, or `null`.
  final String? description;

  /// The name of the rule in the `Inconsistent` issue for two keys that parse to the same key.
  static const uniqueKeys = 'unique_keys';

  @override
  Checked<Map<String, V>> check(ParseContext context, Object? data) {
    // Under `Coercion.fromText`, an empty text is an empty map. XML gives an empty element `<x/>` as an empty text.
    if (data == '' && context.coercion == .fromText) return check(context, const <String, Object?>{});
    if (data is! Map<String, Object?>) return mismatch(.object, data);

    final backstop = context.policy.maxKeysPerObject;
    if (data.length > backstop) {
      return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: backstop))));
    }

    final issues = [
      if (maxKeys case final max? when data.length > max) Issue(TooLarge(Bound(measure: .items, limit: max))),
    ];
    final (values, all) = _checkEntries(context, issues, data);
    return passOrFail(all, () => Map.unmodifiable(values));
  }

  /// Parses each key and each value of the [data], and gives the values and the [issues] with the issues of each entry.
  ///
  /// If the issues are more than the limit of the [context], the step stops.
  (Map<String, V>, List<Issue>) _checkEntries(ParseContext context, List<Issue> issues, Map<String, Object?> data) {
    final values = <String, V>{};
    final all = [...issues];
    final receivedKeys = <String, String>{};
    for (final MapEntry(key: received, value: element) in data.entries) {
      final (parsedKey, keyIssues) = _keyOf(context, received);
      all.addAll([...keyIssues, ..._sameKey(receivedKeys, parsedKey, received)]);
      final parsed = value.parse(element, context: context);
      if (parsed case Pass(value: final item) when parsedKey != null) values[parsedKey] = item;
      if (parsed case Fail(issues: final valueIssues)) all.addAll(valueIssues.prefixed(FieldKey(received)));
      if (!capIssues(context, all)) break;
    }
    return (values, all);
  }

  /// Parses the [received] key with the rule [key]. Gives the key, or `null` and the issues of the key.
  (String?, List<Issue>) _keyOf(ParseContext context, String received) =>
      switch (key?.parse(received, context: context)) {
        null => (received, const []),
        Pass(:final value) => (value, const []),
        Fail(:final issues) => (null, [...issues.prefixed(FieldKey(received)).keyed()]),
      };

  /// Gives an `Inconsistent` issue if an earlier key of the map parsed to the [parsedKey].
  ///
  /// Else, the step adds the [received] key to the [seen] keys.
  static List<Issue> _sameKey(Map<String, String> seen, String? parsedKey, String received) {
    if (parsedKey == null) return const [];
    if (seen[parsedKey] case final first?) {
      return [
        Issue(
          Inconsistent([first, received], uniqueKeys),
          at: IssuePath([FieldKey(received)]),
          received: Recorded(received),
          atKey: true,
        ),
      ];
    }
    seen[parsedKey] = received;
    return const [];
  }

  @override
  SchemaDescription describe() => .new(
    'map',
    constraints: withoutNulls({'maxKeys': maxKeys}),
    children: {'value': value.describe(), 'key': ?key?.describe()},
    description: description,
  );
}
