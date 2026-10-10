/// The helpers on `Issues` for the code of a client.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// Finds the issues of a problem by kind and by field.
extension ClientIssues on Issues {
  /// Whether an issue has the kind [K].
  bool has<K extends IssueKind>() => any((issue) => issue.kind is K);

  /// The kind of the first issue with the kind [K], or `null`.
  K? firstOf<K extends IssueKind>() {
    for (final issue in this) {
      if (issue.kind case final K kind) return kind;
    }
    return null;
  }

  /// The issues of the field [pointer] and of each field in it, for example `/body/lines`.
  Iterable<Issue> within(String pointer) =>
      where((issue) => issue.pointer == pointer || (issue.pointer?.startsWith('$pointer/') ?? false));

  /// The issues with a pointer, for each pointer. A form shows each list next to its field.
  Map<String, List<Issue>> byField() {
    final fields = <String, List<Issue>>{};
    for (final issue in this) {
      if (issue.pointer case final pointer? when pointer.isNotEmpty) (fields[pointer] ??= []).add(issue);
    }
    return fields;
  }

  /// The issues whose pointer is not one of [claimed]. Show them in a banner.
  List<Issue> unclaimed(Iterable<String> claimed) {
    final shown = claimed.toSet();
    return [
      for (final issue in this)
        if (!shown.contains(issue.pointer)) issue,
    ];
  }
}
