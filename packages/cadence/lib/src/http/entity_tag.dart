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
  static EntityTag? parse(String text) => switch (parseList(text)) {
    [final tag] => tag,
    _ => null,
  };

  /// Parses a list of tags with commas between them, as in `If-Match`. Gives `null` if [text] is not a list of tags.
  ///
  /// A comma can be in a tag, so the parser reads each tag to its closing quote.
  static List<EntityTag>? parseList(String text) {
    final tags = <EntityTag>[];
    var i = 0;
    void skipSpace() {
      while (i < text.length && (text[i] == ' ' || text[i] == '\t')) {
        i++;
      }
    }

    while (true) {
      skipSpace();
      final weak = text.startsWith('W/', i);
      if (weak) i += 2;
      if (i >= text.length || text[i] != '"') return null;
      final end = text.indexOf('"', i + 1);
      if (end < 0) return null;
      tags.add(EntityTag(text.substring(i + 1, end), weak: weak));
      i = end + 1;
      skipSpace();
      if (i == text.length) return tags;
      if (text[i] != ',') return null;
      i++;
    }
  }

  /// The strong comparison: the two tags are not weak, and they have the same [opaque] text.
  bool strongMatch(EntityTag other) => !weak && !other.weak && opaque == other.opaque;

  /// The weak comparison: the two tags have the same [opaque] text.
  bool weakMatch(EntityTag other) => opaque == other.opaque;

  @override
  String toString() => '${weak ? 'W/' : ''}"$opaque"';
}
