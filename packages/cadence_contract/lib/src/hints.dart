part of 'issue.dart';

/// Help that tells the caller how to correct an issue.
sealed class Hint {
  /// Makes a hint.
  const Hint();

  /// The text of the hint. Each subclass gives it.
  @override
  // The declaration tells DCM that each subclass gives a text. It is not a new implementation.
  // ignore: avoid-unnecessary-overrides
  String toString();
}

/// The caller possibly meant [candidate], for example a field name with a typing error.
final class DidYouMean extends Hint {
  /// Makes a hint with [candidate].
  const DidYouMean(this.candidate);

  /// The value that the caller possibly meant.
  final String candidate;

  @override
  String toString() => 'DidYouMean($candidate)';
}

/// An example of a correct value.
final class Expected extends Hint {
  /// Makes a hint with [example].
  const Expected(this.example);

  /// A correct value.
  final Object? example;

  @override
  String toString() => 'Expected(${example ?? 'null'})';
}

/// The values that are correct.
final class AllowedValues extends Hint {
  /// Makes a hint with [values].
  const AllowedValues(this.values);

  /// All correct values.
  final List<Object?> values;

  @override
  String toString() => 'AllowedValues($values)';
}

/// The reason why a rule applies, for example for a rule between two fields.
final class Because extends Hint {
  /// Makes a hint with [reason].
  const Because(this.reason);

  /// The reason, in words for the caller.
  final String reason;

  @override
  String toString() => 'Because($reason)';
}

/// The resource is not in the requested API version, but it is in the [versions].
final class AvailableIn extends Hint {
  /// Makes a hint with [versions].
  const AvailableIn(this.versions);

  /// The API versions that have the resource.
  final List<ApiVersion> versions;

  @override
  String toString() => 'AvailableIn(${versions.join(', ')})';
}

/// The time to wait before the caller tries again.
final class RetryAfter extends Hint {
  /// Makes a hint with [after].
  const RetryAfter(this.after);

  /// The time to wait.
  final Duration after;

  @override
  String toString() => 'RetryAfter($after)';
}
