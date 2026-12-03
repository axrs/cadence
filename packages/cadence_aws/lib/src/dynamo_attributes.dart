/// The attribute values of DynamoDB that the stores write and read.
///
/// The library does not export this file. Only the stores of this package use it.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// Gives the attribute value of the text [value].
Map<String, Object?> textValue(String value) => {'S': value};

/// Gives the attribute value of the number [value].
Map<String, Object?> numberValue(int value) => {'N': '$value'};

/// Gives the attribute value of the time [at], as a number of milliseconds since the epoch.
Map<String, Object?> millisValue(DateTime at) => numberValue(at.millisecondsSinceEpoch);

/// Gives the value of the attribute [name] of the [item], with the [type] of DynamoDB, for example `S`.
///
/// If the item does not have the attribute, gives `null`.
String? attributeOf(String type, String name, Map<String, Object?> item) =>
    (item[name] as Map<String, Object?>?)?[type] as String?;

/// Gives the text of the attribute [name] of the [item], or `null` if the item does not have the attribute.
String? textOf(String name, Map<String, Object?> item) => attributeOf('S', name, item);

/// Gives the number of the attribute [name] of the [item], or 0 if the item does not have the attribute.
int intOf(String name, Map<String, Object?> item) => int.parse(attributeOf('N', name, item) ?? '0');

/// Gives the items of the [output] of a `Query` or a `Scan`, or an empty list if the output has no items.
List<Map<String, Object?>> itemsOf(Map<String, Object?> output) => _maps(output['Items']);

/// Gives the items of the [table] in the [output] of a `BatchGetItem`, or an empty list.
List<Map<String, Object?>> responsesOf(String table, Map<String, Object?> output) => switch (output['Responses']) {
  final Map<String, Object?> responses => _maps(responses[table]),
  _ => const [],
};

/// Gives the maps in the list [value], or an empty list if the [value] is not a list.
List<Map<String, Object?>> _maps(Object? value) => switch (value) {
  final List<Object?> list => [...list.whereType<Map<String, Object?>>()],
  _ => const [],
};

/// Whether the [issues] tell that a condition of DynamoDB failed.
bool isConditionFailed(Issues issues) => issues.any(
  (issue) => switch (issue.kind) {
    Conflict(reason: 'condition_failed') => true,
    // An issue has many kinds, and an app adds its own. The other kinds share one answer.
    // ignore: avoid-wildcard-cases-with-sealed-classes
    _ => false,
  },
);
