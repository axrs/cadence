/// Reads the paging and the sort of a list endpoint from the query: `limit`, `sort`, `cursor` and `offset`.
library;

import '../checked.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issue_path.dart';
import '../rules/number_rules.dart';
import '../rules/rule_support.dart';
import '../schema.dart';
import 'paging.dart';

/// Reads `limit`, `sort` and `cursor` from [query] with [paging]. Each issue has a path relative to the query.
///
/// The verifier of the policy in [context] verifies the cursor. With no verifier, the cursor is `InvalidCursor`.
///
/// If `limit`, `sort` or `cursor` is not correct, gives a `Fail` with every issue.
Checked<PageRequest<S>> readPage<S extends Enum>(
  Paging<S> paging,
  ParseContext context,
  Map<String, List<String>> query,
) {
  final (limit, limitIssues) = _readLimit(paging, context, query['limit']?.firstOrNull);
  final issues = [...limitIssues];
  final sort = _readSort(paging, query['sort']?.join(','), issues, context: context);
  final (cursor, cursorIssues) = _readCursor(context, query, sort: sort);
  issues.addAll(cursorIssues);
  final maxOffset = paging.maxOffset;
  if (maxOffset == null) return passOrFail(issues, () => PageRequest(limit: limit, sort: sort, cursor: cursor));
  final (offset, offsetIssues) = _readOffset(maxOffset, context, query, cursor: cursor);
  return passOrFail(
    [...issues, ...offsetIssues],
    () => PageRequest(limit: limit, sort: sort, cursor: cursor, offset: offset, maxOffset: maxOffset),
  );
}

/// Reads the limit of the page from the [text] of `?limit=`. If the text is `null`, gives the limit of the [paging].
(int, List<Issue>) _readLimit(Paging<Enum> paging, ParseContext context, String? text) {
  if (text == null) return (paging.limit, const []);
  return switch (const Integer(min: 1).parse(text, context: context)) {
    Pass(:final value) when value > paging.maxLimit => (
      paging.limit,
      [
        Issue(
          TooLarge(Bound(measure: .value, limit: paging.maxLimit)),
          at: const IssuePath([FieldKey('limit')]),
          received: Recorded(text),
        ),
      ],
    ),
    Pass(:final value) => (value, const []),
    Fail(:final issues) => (paging.limit, [...issues.prefixed(const FieldKey('limit'))]),
  };
}

/// Reads the cursor of `?cursor=` in the [query]. The cursor must agree with the [sort] and the other parameters.
(Cursor?, List<Issue>) _readCursor(
  ParseContext context,
  Map<String, List<String>> query, {
  required List<SortKey<Enum>> sort,
}) {
  final text = query['cursor']?.firstOrNull;
  if (text == null) return (null, const []);
  const at = FieldKey('cursor');
  return switch (context.policy.cursors?.verify(text, query: normalQuery(sort, query))) {
    Pass(:final value) => (value, const []),
    Fail(:final issues) => (null, [...issues.prefixed(at)]),
    null => (
      null,
      [
        Issue(const InvalidCursor(), at: const IssuePath([at])),
      ],
    ),
  };
}

/// Reads the offset of offset paging from `offset` or from the [cursor]. Gives the offset and its issues.
///
/// A query with a cursor and `offset` is `Inconsistent`. The cursor of offset paging has one key: the offset. If
/// the result has issues, the offset is 0.
(int, List<Issue>) _readOffset(
  int maxOffset,
  ParseContext context,
  Map<String, List<String>> query, {
  required Cursor? cursor,
}) {
  final text = query['offset']?.firstOrNull;
  if (cursor != null) return _offsetOfCursor(maxOffset, cursor, withOffset: text != null);
  if (text == null) return (0, const []);
  return switch (Integer(min: 0, max: maxOffset).parse(text, context: context)) {
    Pass(:final value) => (value, const []),
    Fail(:final issues) => (0, [...issues.prefixed(const FieldKey('offset'))]),
  };
}

/// Reads the offset from the one key of the [cursor] of offset paging. A query [withOffset] is `Inconsistent`.
(int, List<Issue>) _offsetOfCursor(int maxOffset, Cursor cursor, {required bool withOffset}) {
  final issues = [
    if (withOffset)
      Issue(const Inconsistent(['cursor', 'offset'], 'cursor_with_offset'), at: const IssuePath([FieldKey('offset')])),
  ];
  if (cursor.keys case [final int offset] when offset >= 0 && offset <= maxOffset) return (offset, issues);
  return (
    0,
    [
      ...issues,
      Issue(const InvalidCursor(), at: const IssuePath([FieldKey('cursor')])),
    ],
  );
}

/// Reads the keys of the sort of [paging] from [text], the text of `sort=`. Adds each problem to [issues].
///
/// If [text] is `null`, the function reads the default sort and drops the keys that are not valid. The function
/// stops at the cap of issues of [context].
List<SortKey<S>> _readSort<S extends Enum>(
  Paging<S> paging,
  String? text,
  List<Issue> issues, {
  required ParseContext context,
}) {
  final sink = text == null ? null : issues;
  final byName = {for (final field in paging.sorts.reversed) field.name: field};
  final allowed = List<Object?>.unmodifiable([for (final field in paging.sorts) field.name]);
  final keys = <SortKey<S>>[];
  final firstOf = <S, int>{};
  for (final (index, item) in (text ?? paging.defaultSort).split(',').map((item) => item.trim()).indexed) {
    final at = IssuePath([const FieldKey('sort'), ItemIndex(index)]);
    final descending = item.startsWith('-');
    final field = byName[descending ? item.substring(1) : item];
    if (field == null) {
      sink?.add(Issue(NotOneOf(allowed), at: at, received: Recorded(item)));
    } else if (firstOf[field] case final first?) {
      sink?.add(Issue(DuplicateItem(first), at: at, received: Recorded(item)));
    } else {
      firstOf[field] = index;
      keys.add(SortKey(field, descending: descending));
    }
    if (sink != null && !capIssues(context, sink)) break;
  }
  return List.unmodifiable(keys);
}
