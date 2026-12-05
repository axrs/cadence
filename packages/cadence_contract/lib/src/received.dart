part of 'issue.dart';

/// What an issue keeps of the value that the caller sent.
sealed class Received {
  /// Makes a record of the received value.
  const Received();
}

/// The issue keeps the received value, and the problem details can show it.
final class Recorded extends Received {
  /// Keeps [value].
  const Recorded(this.value);

  /// The value that the caller sent.
  final Object? value;

  @override
  String toString() => 'Recorded(${value ?? 'null'})';
}

/// The issue does not keep the received value, because the value is sensitive.
final class Redacted extends Received {
  /// Records that a sensitive value was received. [length] is the length of the original value, if it is known.
  const Redacted({this.length});

  /// The length of the original value, or `null` if it is not known.
  final int? length;

  @override
  String toString() => length == null ? 'Redacted()' : 'Redacted(length: $length)';
}

/// The issue has no record of a received value.
final class Unrecorded extends Received {
  /// Makes the empty record.
  const Unrecorded();

  @override
  String toString() => 'Unrecorded()';
}
