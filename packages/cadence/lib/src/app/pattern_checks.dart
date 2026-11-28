/// The startup check of the text patterns in the incoming contracts.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'startup_issues.dart';

/// Gives a warning for each text rule of the incoming contract of [endpoint] that has a `pattern` and
/// no `maxLength`.
///
/// The check reads the description of the contract: each part of the request, and each object, list, map, union and
/// reference in it. The warning gives the name of the endpoint and the path of the field in the description, for
/// example `/body/tags/item`. A client sends the text, and the time of a pattern with nested quantifiers grows
/// exponentially with the length of the text. The outgoing contracts get no check, because the app makes their
/// values.
List<Issue> checkTextPatterns(Endpoint<Object?> endpoint) => collectStartupIssues((startup) {
  for (final path in _unboundedPatterns(const [], endpoint.incoming.describe())) {
    startup.route(
      endpoint.name,
      Inconsistent(path, 'pattern_without_max_length'),
      'the field /${path.join('/')} of the contract ${endpoint.incoming.name} has a pattern and no maxLength. The '
      'time of a pattern can grow exponentially with the length of the text. Give the TextRule a maxLength.',
      severity: .warning,
    );
  }
});

/// Gives the path of each text rule in [description] that has a pattern and no maximum length.
///
/// The [path] is the path of [description] in the description of the contract.
Iterable<List<String>> _unboundedPatterns(List<String> path, SchemaDescription description) sync* {
  if (_isUnbounded(description)) yield path;
  for (final MapEntry(:key, :value) in description.children.entries) {
    yield* _unboundedPatterns([...path, key], value);
  }
}

/// Whether [description] is a text rule with a pattern and no maximum length.
bool _isUnbounded(SchemaDescription description) =>
    description.type == 'string' &&
    description.constraints['pattern'] != null &&
    description.constraints['maxLength'] == null;
