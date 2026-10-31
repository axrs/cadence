/// An issue that a store kept as text, and read again.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'json_data.dart';

/// An issue kind that a SQLite store read from a row: the code, the status, the params and the visibility.
///
/// The store cannot make the original kind again, because only the app knows its classes. Thus a relay sees the
/// issues of the last failed attempt with this kind.
final class StoredIssue extends DomainIssue {
  /// Makes the kind with the [code], the [status] and the [params].
  const StoredIssue(this.code, {required this.status, this.params = const {}, this.internal = false});

  /// Reads the issues from the JSON value of a row. A value that is not a list of issues gives `null`.
  static Issues? fromJson(Object? json) {
    if (json is! List<Object?> || json.isEmpty) return null;
    final issues = <Issue>[
      for (final item in json)
        if (item case {'code': final String code, 'status': final int status}) _issueOf(item, code, status),
    ];
    return switch (issues) {
      [final first, ...final rest] => Issues.of(first, rest),
      _ => null,
    };
  }

  static Issue _issueOf(Map<Object?, Object?> item, String code, int status) => .new(
    StoredIssue(
      code,
      status: status,
      params: switch (item['params']) {
        final Map<String, Object?> params => params,
        _ => const {},
      },
      internal: item['internal'] == true,
    ),
  );

  /// Gives the [issues] as a JSON value for a row. If the params of an issue are not Data, the issue keeps no params.
  static List<Map<String, Object?>> toJson(Issues issues) => [
    for (final issue in issues)
      {
        'code': issue.code,
        'status': issue.kind.status,
        'params': fromJsonText(jsonText(issue.params).valueOrNull) ?? const <String, Object?>{},
        'internal': issue.visibility == .internal,
      },
  ];

  @override
  final String code;

  @override
  final int status;

  @override
  final Map<String, Object?> params;

  /// Whether the original kind was internal. Then the client does not see the issue.
  final bool internal;

  @override
  Visibility get visibility => internal ? .internal : .public;

  @override
  IssueInfo<StoredIssue> get descriptor => .new(code, status: status);
}
