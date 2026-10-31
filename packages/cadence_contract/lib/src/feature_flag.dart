/// The description of a feature flag.
library;

/// A feature flag with the [name] and the value [fallback]. The value is a `bool`, a `String`, an `int` or a `double`.
///
/// The flag is `const`, so an endpoint and a handler can name it. The source of the flags gives its value for each
/// request. If the source does not know the flag, or gives a value of an other type, the value is [fallback].
///
/// ```dart
/// const newCheckout = FeatureFlag('new-checkout', false);
/// const searchRanking = FeatureFlag('search-ranking', 'classic');
/// ```
final class FeatureFlag<T extends Object> {
  /// Makes the flag [name] with the value [fallback].
  const FeatureFlag(this.name, this.fallback, {this.description});

  /// The name of the flag in the source, for example `new-checkout`.
  final String name;

  /// The value if the source does not know the flag.
  final T fallback;

  /// A description for people, or `null`.
  final String? description;

  @override
  String toString() => 'FeatureFlag($name, $fallback)';
}
