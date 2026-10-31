/// The fields of a response that a client selected with `?fields=` (sparse fieldsets).
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../http/entity_tag.dart';

/// The paths of the Data of a response that the encoder keeps. [SelectedFields.all] keeps the whole response.
///
/// A path is the keys of the objects, with a dot between them, for example `price.amount`. A list in the path applies
/// the rest of the path to each item. A path that is not in the Data gives no key. If [inItems] is `true`, the Data is
/// a page: the paths apply to each item of `items`, and the other keys of the page stay.
final class SelectedFields {
  /// Keeps the [paths]. If [paths] is empty, keeps the whole response.
  const SelectedFields(this.paths, {this.inItems = false});

  /// Keeps the whole response.
  static const all = SelectedFields([]);

  /// The selected paths, in the sequence of the query.
  final List<String> paths;

  /// Whether the paths apply to each item of a page.
  final bool inItems;

  /// Whether the response is whole.
  bool get isAll => paths.isEmpty;

  /// Gives a copy of [data] with only the selected paths. If [isAll] is `true`, gives [data].
  Object? keep(Object? data) {
    if (isAll) return data;
    final tree = _tree(paths);
    if (!inItems) return _keep(data, tree);
    return switch (data) {
      {'items': final List<Object?> items} => {
        ...data as Map<String, Object?>,
        'items': [for (final item in items) _keep(item, tree)],
      },
      _ => data,
    };
  }

  /// Gives the entity tag of the selected Data for the entity tag [etag] of the whole resource.
  ///
  /// The same resource and the same selection give the same tag, so a conditional request can get `304`. An other
  /// selection gives an other tag. A weak tag stays weak. If [isAll] is `true` or [etag] is not a tag, gives [etag].
  String etag(String etag) {
    if (isAll) return etag;
    final tag = EntityTag.parse(etag);
    if (tag == null) return etag;
    final digest = sha256.convert(utf8.encode('${tag.opaque}\n${paths.join(',')}')).bytes.sublist(0, 18);
    return EntityTag(base64Url.encode(digest), weak: tag.weak).toString();
  }

  /// The tree of [paths]. A `null` value keeps the whole value of the key. A shorter path wins over a longer one.
  static Map<String, Object?> _tree(List<String> paths) {
    final tree = <String, Object?>{};
    for (final path in paths) {
      var node = tree;
      final keys = path.split('.');
      for (final (index, key) in keys.indexed) {
        if (node.containsKey(key) && node[key] == null) break;
        if (index == keys.length - 1) {
          node[key] = null;
        } else {
          node = (node[key] ??= <String, Object?>{}) as Map<String, Object?>;
        }
      }
    }
    return tree;
  }

  static Object? _keep(Object? data, Map<String, Object?> tree) => switch (data) {
    final Map<String, Object?> object => {
      for (final MapEntry(:key, value: inner) in tree.entries)
        if (object.containsKey(key)) key: inner is Map<String, Object?> ? _keep(object[key], inner) : object[key],
    },
    final List<Object?> items => [for (final item in items) _keep(item, tree)],
    _ => data,
  };

  @override
  String toString() =>
      isAll ? 'SelectedFields.all' : 'SelectedFields(${paths.join(', ')}${inItems ? ', in items' : ''})';
}
