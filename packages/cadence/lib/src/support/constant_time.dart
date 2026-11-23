/// The comparison of two secrets in constant time.
library;

/// Gives `true` if [a] and [b] have the same bytes.
///
/// The time depends only on the lengths, not on the first different byte. Use this function to compare a secret,
/// a signature or a hash. A comparison that stops at the first difference tells an attacker how much of a guess is
/// correct.
bool constantTimeEquals(List<int> a, List<int> b) {
  var difference = a.length ^ b.length;
  for (var i = 0; i < a.length; i++) {
    // The loop keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    difference |= a[i] ^ (i < b.length ? b[i] : 0);
  }
  return difference == 0;
}
