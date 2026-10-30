/// The value of one field of a JSON merge patch (RFC 7396).
library;

/// The change that a merge patch makes to one field.
///
/// A merge patch tells a missing key from a key with `null`:
///
/// - A missing key is [Patch.absent]. The field keeps its value.
/// - A key with `null` is [Patch.cleared]. The field loses its value.
/// - A key with a value is [Patch.set]. The field gets the value.
///
/// `ObjectReader.patch` reads a field into a [Patch]. A field that is not nullable cannot be cleared.
///
/// ```dart
/// final note = f.patch('note', const TextRule(maxLength: 200), clearable: true);
/// // Later: product.note = note().valueOr(product.note);
/// ```
sealed class Patch<T> {
  const Patch._();

  /// The key is missing. The field keeps its value.
  const factory Patch.absent() = PatchAbsent<T>;

  /// The key has `null`. The field loses its value.
  const factory Patch.cleared() = PatchCleared<T>;

  /// The key has a value. The field gets [value].
  const factory Patch.set(T value) = PatchSet<T>;

  /// Whether the key is missing.
  bool get isAbsent => this is PatchAbsent<T>;

  /// Gives the result of the function for the change: [absent], [cleared] or [set].
  R fold<R>({required R Function() absent, required R Function() cleared, required R Function(T value) set}) =>
      switch (this) {
        PatchAbsent() => absent(),
        PatchCleared() => cleared(),
        PatchSet(:final value) => set(value),
      };

  /// Gives the new value of a field that has the value [current].
  ///
  /// If the key is missing, gives [current]. If the key has `null`, gives `null`. Else gives the value of the patch.
  T? valueOr(T? current) => switch (this) {
    PatchAbsent() => current,
    PatchCleared() => null,
    PatchSet(:final value) => value,
  };

  /// Gives the entry of the field [key] in the Data of a merge patch.
  ///
  /// A missing key gives no entry, a cleared key gives `null`, and a value gives the Data that [toData] makes. If
  /// [toData] is `null`, the value must be Data. Use the result with a spread, for example `...note.entry('note')`.
  Map<String, Object?> entry(String key, {Object? Function(T value)? toData}) => switch (this) {
    PatchAbsent() => const {},
    PatchCleared() => {key: null},
    PatchSet(:final value) => {key: toData == null ? value : toData(value)},
  };

  @override
  String toString() => switch (this) {
    PatchAbsent() => 'Patch.absent()',
    PatchCleared() => 'Patch.cleared()',
    PatchSet(:final value) => 'Patch.set($value)',
  };
}

/// The key is missing. The field keeps its value.
final class PatchAbsent<T> extends Patch<T> {
  /// Makes the change for a missing key.
  const PatchAbsent() : super._();

  @override
  bool operator ==(Object other) => other is PatchAbsent;

  @override
  int get hashCode => (PatchAbsent).hashCode;
}

/// The key has `null`. The field loses its value.
final class PatchCleared<T> extends Patch<T> {
  /// Makes the change for a key with `null`.
  const PatchCleared() : super._();

  @override
  bool operator ==(Object other) => other is PatchCleared;

  @override
  int get hashCode => (PatchCleared).hashCode;
}

/// The key has a value. The field gets [value].
final class PatchSet<T> extends Patch<T> {
  /// Makes the change for a key with [value].
  const PatchSet(this.value) : super._();

  /// The new value of the field.
  final T value;

  @override
  bool operator ==(Object other) => other is PatchSet && other.value == value;

  @override
  int get hashCode => Object.hash(PatchSet, value);
}
