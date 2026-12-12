/// The entity tags of the headers `ETag`, `If-Match` and `If-None-Match` (RFC 9110, section 8.8.3).
library;

/// One entity tag, for example `"prd_1.3"` or `W/"prd_1.3"`.
final class EntityTag {
  /// Makes the tag with the [opaque] text between the quotes.
  const EntityTag(this.opaque, {this.weak = false});

  /// The text between the quotes.
  final String opaque;

  /// `true` for a weak tag, which starts with `W/`.
  final bool weak;

  /// Parses one tag, for example the value of `ETag`. Gives `null` if [text] is not a tag.
  static EntityTag? tryParse(String text) => switch (tryParseList(text)) {
    [final tag] => tag,
    _ => null,
  };

  /// Parses a list of tags with commas between them, as in `If-Match`. Gives `null` if [text] is not a list of tags.
  ///
  /// A comma can be in a tag, so the parser reads each tag to its closing quote. The parser skips an empty element,
  /// for example in `"a",,"b"` or `"a",`, as RFC 9110 section 5.6.1 tells a recipient to do. A list with no tag
  /// gives `null`.
  static List<EntityTag>? tryParseList(String text) {
    final tags = <EntityTag>[];
    var i = 0;
    while (true) {
      i = _skipSpace(text, i);
      if (i < text.length && text[i] == ',') {
        i++;
        continue;
      }
      if (i == text.length) return tags.isEmpty ? null : tags;
      final read = _tagAt(text, i);
      if (read == null) return null;
      tags.add(read.$1);
      i = _skipSpace(text, read.$2);
      if (i == text.length) return tags;
      if (text[i] != ',') return null;
      i++;
    }
  }

  /// Gives the offset of the first character of [text] at or after [start] that is not a space or a tab.
  static int _skipSpace(String text, int start) {
    var i = start;
    while (i < text.length && (text[i] == ' ' || text[i] == '\t')) {
      i++;
    }
    return i;
  }

  /// Reads one tag at [start] of [text]. Gives the tag and the offset after its closing quote, or `null` if there
  /// is no tag at [start].
  static (EntityTag, int)? _tagAt(String text, int start) {
    final weak = text.startsWith('W/', start);
    final open = weak ? start + 2 : start;
    if (open >= text.length || text[open] != '"') return null;
    final end = text.indexOf('"', open + 1);
    if (end < 0) return null;
    return (EntityTag(text.substring(open + 1, end), weak: weak), end + 1);
  }

  /// The content codings that `CompressionInterceptor` puts in a strong tag, for example `"v1-gzip"`.
  static const contentCodings = {'gzip', 'x-gzip', 'br', 'deflate', 'zstd', 'compress'};

  /// Gives the strong tag of the body with the content [coding], for example `"v1-gzip"` for `"v1"`. A body with a
  /// coding is another representation, so it needs another strong tag (RFC 9110, section 8.8.3.3).
  ///
  /// If this tag is weak, or [coding] is not in [contentCodings], gives `null`.
  EntityTag? withCoding(String coding) => weak || !contentCodings.contains(coding) ? null : .new('$opaque-$coding');

  /// The strong comparison, which also accepts the tag of this tag with a content coding.
  ///
  /// The [other] tag matches if it is this tag, or this tag with a coding of [contentCodings], for example `"v1-gzip"`
  /// for `"v1"`. Thus a client that got a compressed body can send its tag in `If-Match`.
  bool strongMatchAnyCoding(EntityTag other) => strongMatch(other) || !weak && !other.weak && _coded(other.opaque);

  /// The weak comparison, which also accepts the tag of this tag with a content coding.
  bool weakMatchAnyCoding(EntityTag other) => weakMatch(other) || _coded(other.opaque);

  bool _coded(String text) => text.startsWith('$opaque-') && contentCodings.contains(text.substring(opaque.length + 1));

  /// The strong comparison: the two tags are not weak, and they have the same [opaque] text.
  bool strongMatch(EntityTag other) => !weak && !other.weak && opaque == other.opaque;

  /// The weak comparison: the two tags have the same [opaque] text.
  bool weakMatch(EntityTag other) => opaque == other.opaque;

  @override
  String toString() => '${weak ? 'W/' : ''}"$opaque"';
}
