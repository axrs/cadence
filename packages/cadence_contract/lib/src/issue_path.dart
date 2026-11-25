/// The source of an issue and the path to the value that has the issue.
library;

/// The part of the exchange where an issue occurs.
///
/// The first five sources are parts of the request. An issue from one of these sources has a JSON Pointer that
/// starts with the name of the source, for example `/body/sku`.
enum IssueSource {
  /// A parameter of the URL path.
  path,

  /// A parameter of the query string.
  query,

  /// A header of the request.
  header,

  /// A cookie of the request.
  cookie,

  /// The body of the request.
  body,

  /// The authentication or the permissions of the caller.
  auth,

  /// The resource that the request is about, for example its state or its version.
  resource,

  /// A store of the app, for example a database.
  store,

  /// A system that the app calls.
  upstream,

  /// The app itself.
  internal;

  /// Whether this source is a part of the request.
  ///
  /// If it is, the pointer of an [IssuePath] starts with the name of this source.
  bool get inRequest => index <= body.index;
}

/// One step in an [IssuePath]: a [FieldKey] or an [ItemIndex].
sealed class PathSegment {
  /// Makes a segment.
  const PathSegment();

  /// The text of this segment in a JSON Pointer, with the RFC 6901 escapes.
  String get escaped;
}

/// A step to a named field of an object or a map.
final class FieldKey extends PathSegment {
  /// Makes a step to the field [name].
  const FieldKey(this.name);

  /// The name of the field.
  final String name;

  /// Changes `~` to `~0` and `/` to `~1`, as RFC 6901 tells.
  ///
  /// The order is important. Change `~` first, because the escape for `/` contains `~`.
  @override
  String get escaped => name.replaceAll('~', '~0').replaceAll('/', '~1');

  @override
  bool operator ==(Object other) => other is FieldKey && other.name == name;

  @override
  int get hashCode => Object.hash(FieldKey, name);

  @override
  String toString() => 'FieldKey($name)';
}

/// A step to an item of a list.
final class ItemIndex extends PathSegment {
  /// Makes a step to the item at [index].
  const ItemIndex(this.index);

  /// The position of the item. The first item has the index 0.
  final int index;

  @override
  String get escaped => '$index';

  @override
  bool operator ==(Object other) => other is ItemIndex && other.index == index;

  @override
  int get hashCode => Object.hash(ItemIndex, index);

  @override
  String toString() => 'ItemIndex($index)';
}

/// The path to the value that has an issue.
///
/// A path starts from a source root, for example [body], or it is relative and starts from [root]. Use `/` to add
/// a step:
///
/// ```dart
/// IssuePath.body / 'lines' / 0 / 'productId'   // the pointer is /body/lines/0/productId
/// ```
///
/// A relative path is for contracts and schemas. The reader that parses them puts the path under its source.
final class IssuePath {
  /// Makes a relative path with [segments].
  const IssuePath(List<PathSegment> segments) : source = null, _first = null, _rest = segments;

  /// Makes the root path of [source], without segments.
  const IssuePath.from(IssueSource this.source) : _first = null, _rest = const [];

  const IssuePath._(this.source, this._first, this._rest);

  /// The empty relative path.
  static const root = IssuePath([]);

  /// The root of the request body.
  static const body = IssuePath.from(.body);

  /// The root of the query string.
  static const query = IssuePath.from(.query);

  /// The root of the request headers.
  static const header = IssuePath.from(.header);

  /// The root of the parameters of the URL path.
  static const path = IssuePath.from(.path);

  /// The root of the request cookies.
  static const cookie = IssuePath.from(.cookie);

  /// The source of the path, or `null` for a relative path.
  final IssueSource? source;

  /// The first steps of the path, or `null`. Each [prefixed] adds one step to the start of this chain.
  ///
  /// A prefix does not copy the steps. Thus a parse that adds a step at each level of a deep value stays linear.
  final _Step? _first;

  /// The steps that come after the steps of [_first].
  final List<PathSegment> _rest;

  /// The steps from the root to the value. The list cannot be changed.
  List<PathSegment> get segments => switch (_first) {
    null => _rest,
    final first => List.unmodifiable([...first.chain, ..._rest]),
  };

  /// Whether the path has no source and no segments.
  bool get isEmpty => source == null && _first == null && _rest.isEmpty;

  /// The RFC 6901 JSON Pointer of the path, for example `/body/sku`.
  ///
  /// If the [source] is a part of the request, the pointer starts with the name of the source. A relative path
  /// gives a pointer such as `/postcode`. An empty path gives the empty pointer `''`, which is the whole document.
  String get pointer {
    final source = this.source;
    final parts = [if (source != null && source.inRequest) source.name, for (final s in segments) s.escaped];
    return parts.map((part) => '/$part').join();
  }

  /// Returns a new path with [segment] added at the end.
  ///
  /// A [String] adds a [FieldKey], an [int] adds an [ItemIndex], and a [PathSegment] is added as it is. Other
  /// values add a [FieldKey] with the text of the value. This operator does not throw.
  IssuePath operator /(Object segment) => append(switch (segment) {
    final PathSegment s => s,
    final int i => ItemIndex(i),
    final String s => FieldKey(s),
    final o => FieldKey('$o'),
  });

  /// Returns a new path with [segment] added at the end.
  IssuePath append(PathSegment segment) => ._(source, null, List.unmodifiable([...segments, segment]));

  /// Returns a new path with [segment] added at the start. The path keeps its source.
  ///
  /// This method does not copy the segments, so its cost does not change with the length of the path.
  IssuePath prefixed(PathSegment segment) => ._(source, _Step(segment, _first), _rest);

  /// Returns a new path with the segments of this path that starts from [source]. If [source] is `null`, the new
  /// path is relative.
  IssuePath withSource(IssueSource? source) => ._(source, _first, _rest);

  @override
  bool operator ==(Object other) =>
      other is IssuePath && other.source == source && _sameSegments(other.segments, segments);

  @override
  int get hashCode => Object.hash(source, Object.hashAll(segments));

  @override
  String toString() => 'IssuePath(${source?.name ?? 'relative'}, $pointer)';

  static bool _sameSegments(List<PathSegment> a, List<PathSegment> b) =>
      a.length == b.length &&
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);
}

/// One step at the start of an [IssuePath], and a link to the step after it.
final class _Step {
  const _Step(this.segment, this.next);

  final PathSegment segment;

  final _Step? next;

  /// The segments of this step and of each step after it, in sequence.
  Iterable<PathSegment> get chain sync* {
    for (_Step? step = this; step != null; step = step.next) {
      yield step.segment;
    }
  }
}
