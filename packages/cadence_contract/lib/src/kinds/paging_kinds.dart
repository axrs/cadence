part of '../issue_kind.dart';

/// The base of the kinds for the cursor of a page. The default source is query.
sealed class _PagingKind extends IssueKind {
  const _PagingKind();

  @override
  IssueSource get defaultSource => IssueSource.query;
}

/// The cursor is not a cursor of this service: its form is not valid, or its signature does not agree.
final class InvalidCursor extends _PagingKind {
  /// Makes the kind.
  const InvalidCursor();

  /// The public description of this kind.
  static const info = IssueInfo<InvalidCursor>('cadence.invalid_cursor', status: 400);

  @override
  IssueInfo<InvalidCursor> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

/// The cursor is for a different endpoint, API version or query.
final class CursorMismatch extends _PagingKind {
  /// Makes the kind for the [part] that is different: `endpoint`, `version` or `query`.
  const CursorMismatch(this.part);

  /// The public description of this kind.
  static const info = IssueInfo<CursorMismatch>('cadence.cursor_mismatch', status: 400);

  /// The part that is different: `endpoint`, `version` or `query`.
  final String part;

  @override
  IssueInfo<CursorMismatch> get descriptor => info;

  @override
  Map<String, Object?> get params => {'part': part};
}

/// The cursor is too old. Start again from the first page.
final class CursorExpired extends _PagingKind {
  /// Makes the kind.
  const CursorExpired();

  /// The public description of this kind.
  static const info = IssueInfo<CursorExpired>('cadence.cursor_expired', status: 400);

  @override
  IssueInfo<CursorExpired> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}
