/// The codec of the issues that a store keeps as JSON, and the kind of an issue that a store read again.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../codec/json_codec.dart';

/// An issue kind that a store read again: the code, the status, the params and the visibility.
///
/// The store cannot make the original kind again, because only the app knows its classes. Thus a relay sees the
/// issues of the last failed attempt with this kind.
///
/// [toJson] and [fromJson] are the codec of the issues of a failed attempt. An `OutboxStore` and a `JobStore` keep
/// the issues with them. Each issue is a JSON object with these members:
///
/// - `code`: the code of the issue, a string.
/// - `status`: the HTTP status of the kind, an integer.
/// - `params`: the params of the issue, as plain JSON values. If the params are not Data, the object is empty.
/// - `internal`: `true` if the client does not see the issue.
final class StoredIssue extends DomainIssue {
  /// Makes the kind with the [code], the [status] and the [params].
  const StoredIssue(this.code, {required this.status, this.params = const {}, this.internal = false});

  /// Reads the issues from the JSON value that [toJson] gave.
  ///
  /// The [json] is a list of objects. An object without a string `code` and an integer `status` is not an issue.
  /// If the value is not a list, or if the list has no issue, the result is `null`. This method does not throw.
  static Issues? fromJson(Object? json) {
    if (json is! List<Object?>) return null;
    return Issues.tryOf([
      for (final item in json)
        if (item case {'code': final String code, 'status': final int status}) _issueOf(item, code, status),
    ]);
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

  /// Gives the [issues] as a JSON value that a store can keep.
  ///
  /// The params of an issue become plain JSON values, with the JSON codec of the engine. Thus a timestamp, bytes and
  /// a decimal become text, the same as in a JSON response. If the params of an issue are not Data, the issue keeps
  /// no params.
  static List<Map<String, Object?>> toJson(Issues issues) => [
    for (final issue in issues)
      {
        'code': issue.code,
        'status': issue.kind.status,
        'params': _plain(issue.params) ?? const <String, Object?>{},
        'internal': issue.visibility == .internal,
      },
  ];

  static Object? _plain(Object? data) => switch (const JsonCodec().encode(data)) {
    Fail() => null,
    Pass(:final value) => jsonDecode(utf8.decode(value.bytes ?? const [])),
  };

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
