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
  Checked<Map<String, V>> check(Object? data, ParseContext context) {
    // Under `Coercion.fromText`, an empty text is an empty map. XML gives an empty element `<x/>` as an empty text.
    if (data == '' && context.coercion == .fromText) return check(const <String, Object?>{}, context);
    if (data is! Map<String, Object?>) return mismatch(.object, data);

    final backstop = context.policy.maxKeysPerObject;
    if (data.length > backstop) {
      return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: backstop))));
    }

    final issues = <Issue>[];
    if (maxKeys case final max? when data.length > max) {
      issues.add(Issue(TooLarge(Bound(measure: .items, limit: max))));
    }

    final values = <String, V>{};
    final receivedKeys = <String, String>{};
    for (final MapEntry(key: received, value: element) in data.entries) {
      final at = FieldKey(received);
      String? parsedKey = received;
      if (key?.parse(received, context: context) case final parsed?) {
        switch (parsed) {
          case Pass(:final value):
            parsedKey = value;
          case Fail(issues: final keyIssues):
            parsedKey = null;
            issues.addAll(keyIssues.prefixed(at).keyed());
        }
      }
      if (parsedKey != null) {
        if (receivedKeys[parsedKey] case final first?) {
          issues.add(
            Issue(
              Inconsistent([first, received], uniqueKeys),
              at: IssuePath([at]),
              received: Recorded(received),
              atKey: true,
            ),
          );
        } else {
          receivedKeys[parsedKey] = received;
        }
      }
      switch (value.parse(element, context: context)) {
        case Pass(:final value) when parsedKey != null:
          values[parsedKey] = value;
        case Pass():
          break;
        case Fail(issues: final valueIssues):
          issues.addAll(valueIssues.prefixed(at));
      }
      if (!capIssues(context, issues)) break;
    }
    return passOrFail(issues, () => Map.unmodifiable(values));
  }

  @override
  SchemaDescription describe() => .new(
    'map',
    constraints: withoutNulls({'maxKeys': maxKeys}),
    children: {'value': value.describe(), 'key': ?key?.describe()},
    description: description,
  );
}
