/// A range of bytes of a body, as in the `Range` header.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// A range of bytes of a body, from [start] to [end]. The two ends are in the range, as in the `Range` header.
final class ByteRange {
  /// Makes the range from [start] to [end], with the two ends in the range.
  const ByteRange(this.start, this.end);

  /// The index of the first byte.
  final int start;

  /// The index of the last byte.
  final int end;

  /// The number of bytes.
  int get length => end - start + 1;

  @override
  bool operator ==(Object other) => other is ByteRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'bytes $start-$end';
}

/// Gives the bytes of one [ByteRange] of a body. The range is inside the length of the body.
///
/// The function does not throw. A failure gives a `Fail`.
typedef RangeReader = Future<Checked<Stream<List<int>>>> Function(ByteRange range);
