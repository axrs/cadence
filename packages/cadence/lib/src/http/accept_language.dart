/// The choice of a language from the `Accept-Language` header.
library;

/// The most ranges of an `Accept-Language` header that [chooseLanguage] reads.
const _maxRanges = 32;

/// The longest range that [chooseLanguage] reads. A BCP 47 language tag in common use is shorter.
const _maxRangeLength = 35;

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
/// The function reads only the first 32 ranges, and ignores a range that is longer than 35 characters. A language
/// tag is shorter. Thus a long header does not take much time.
///
/// A tag that a range with the quality 0 excludes is never the result. The range `fr;q=0` excludes `fr` and
/// `fr-CA` (RFC 9110, section 12.4.2).
///
/// If the header is `null`, or no range finds a tag, the result is `null`. This function does not throw.
String? chooseLanguage(List<String> available, String? header) {
  if (header == null || available.isEmpty) return null;
  final parsed = [for (final part in header.split(',').take(_maxRanges)) ?_rangeOf(part)];
  final excluded = [
    for (final (range, q) in parsed)
      if (!(q > 0) && range != '*') range.toLowerCase(),
  ];
  final open = [
    for (final tag in available)
      if (!_isExcluded(excluded, tag)) tag,
  ];
  if (open.isEmpty) return null;
  for (final range in _byQuality(parsed)) {
    if (_matchOf(open, range) case final tag?) return tag;
  }
  return null;
}

/// Gives the range and the quality of one [part] of the header, or `null` for a range that is empty or too long.
(String, double)? _rangeOf(String part) {
  final [first, ...parameters] = part.split(';');
  final range = first.trim();
  if (range.isEmpty || range.length > _maxRangeLength) return null;
  var q = 1.0;
  for (final parameter in parameters) {
    final [key, ...value] = parameter.split('=');
    if (key.trim().toLowerCase() == 'q') q = (double.tryParse(value.join('=').trim()) ?? 1).clamp(0, 1).toDouble();
  }
  return (range, q);
}

/// Whether the [tag] is the same as a range in [excluded], or starts with it and a `-`.
bool _isExcluded(List<String> excluded, String tag) {
  final lower = tag.toLowerCase();
  return excluded.any((range) => lower == range || lower.startsWith('$range-'));
}

/// Gives the ranges with a quality above zero: the highest quality first, then the order of the header.
List<String> _byQuality(List<(String, double)> ranges) {
  final sorted = [
    for (final (index, (range, q)) in ranges.indexed)
      if (q > 0) (range, q, index),
  ]..sort((a, b) => a.$2 == b.$2 ? a.$3.compareTo(b.$3) : b.$2.compareTo(a.$2));
  return [for (final (range, _, _) in sorted) range];
}

/// Gives the tag of [open] that the [range] matches, or `null`.
///
/// `*` matches the first tag. Else the range matches the first tag of this list that [open] has:
///
/// 1. A tag that is the same as the range.
/// 2. A tag that is the same as the range with fewer subtags.
/// 3. A tag that starts with the range and a `-`.
String? _matchOf(List<String> open, String range) {
  if (range == '*') return open.first;
  final lower = [for (final tag in open) tag.toLowerCase()];
  var candidate = range.toLowerCase();
  while (true) {
    final index = lower.indexOf(candidate);
    // The lists have the same length, so the index is always in the range.
    // ignore: avoid-unsafe-collection-methods
    if (index >= 0) return open[index];
    final cut = candidate.lastIndexOf('-');
    if (cut < 0) break;
    candidate = candidate.substring(0, cut);
  }
  final index = lower.indexWhere((tag) => tag.startsWith('${range.toLowerCase()}-'));
  // The lists have the same length, so the index is always in the range.
  // ignore: avoid-unsafe-collection-methods
  return index >= 0 ? open[index] : null;
}
