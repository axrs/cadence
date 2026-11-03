/// The choice of a language from the `Accept-Language` header.
library;

/// Chooses the language from [available] that the `Accept-Language` [header] prefers, or `null`.
///
/// The steps are:
///
/// 1. Sort the ranges of the header by quality, from the highest. Ranges with the same quality keep their order.
///    A range with the quality 0 is not acceptable.
/// 2. For each range, find a tag in [available] that is the same, without case. Then shorten the range by its
///    last subtag, and try again. For example, `de-CH` tries `de-CH` and then `de`.
/// 3. If no range finds a tag, a range of the language only, for example `de`, takes the first tag of that
///    language, for example `de-AT`.
/// 4. The range `*` takes the first tag of [available].
///
/// If the header is `null`, or no range finds a tag, the result is `null`. This function does not throw.
String? chooseLanguage(String? header, List<String> available) {
  if (header == null || available.isEmpty) return null;
  final ranges = <(String, double)>[];
  for (final part in header.split(',')) {
    final pieces = part.split(';');
    final range = pieces.first.trim();
    if (range.isEmpty) continue;
    var q = 1.0;
    for (final parameter in pieces.skip(1)) {
      final [key, ...value] = parameter.split('=');
      if (key.trim().toLowerCase() == 'q') q = (double.tryParse(value.join('=').trim()) ?? 1).clamp(0, 1).toDouble();
    }
    if (q > 0) ranges.add((range, q));
  }
  final sorted = [
    for (final (index, (range, q)) in ranges.indexed) (range, q, index),
  ]..sort((a, b) => a.$2 == b.$2 ? a.$3.compareTo(b.$3) : b.$2.compareTo(a.$2));
  final lower = [for (final tag in available) tag.toLowerCase()];
  for (final (range, _, _) in sorted) {
    if (range == '*') return available.first;
    var candidate = range.toLowerCase();
    while (true) {
      final index = lower.indexOf(candidate);
      // The lists have the same length, so the index is always in the range.
      // ignore: avoid-unsafe-collection-methods
      if (index >= 0) return available[index];
      final cut = candidate.lastIndexOf('-');
      if (cut < 0) break;
      candidate = candidate.substring(0, cut);
    }
    final index = lower.indexWhere((tag) => tag.startsWith('${range.toLowerCase()}-'));
    // The lists have the same length, so the index is always in the range.
    // ignore: avoid-unsafe-collection-methods
    if (index >= 0) return available[index];
  }
  return null;
}
