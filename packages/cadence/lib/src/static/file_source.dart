/// The source of the static files of an app, with no `dart:io`.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

/// The facts of one file: its size, the time of its last change, and its strong entity tag.
final class FileInfo {
  /// Makes the facts of a file of [size] bytes.
  ///
  /// Give the [etag] with its quotes, for example `"5a1f-3c"`. It must be a strong tag: it changes each time that
  /// the bytes change.
  const FileInfo({required this.size, required this.modified, required this.etag});

  /// The number of bytes.
  final int size;

  /// The time of the last change of the file.
  final DateTime modified;

  /// The strong entity tag, with its quotes.
  final String etag;

  @override
  String toString() => 'FileInfo($size bytes, $etag)';
}

/// A range of bytes of a file, from [start] to [end]. The two ends are in the range, as in the `Range` header.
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

/// Gives the files that `StaticFiles` serves.
///
/// A path is relative to the root of the source, with `/` between the names, for example `assets/app.js`. It has
/// no dot segment, no `\` and no NUL byte, because `StaticFiles` refuses such a path before it calls the source. A
/// source must not read a file outside its root.
///
/// The methods do not throw. A failure of the source gives a `Fail`.
abstract interface class FileSource {
  /// Gives the facts of the file at [path], or `Pass(null)` if there is no file at [path].
  ///
  /// A folder is not a file, so it gives `Pass(null)`.
  Future<Checked<FileInfo?>> stat(String path);

  /// Gives the bytes of the file at [path], or only the bytes of the [range].
  ///
  /// The `StaticFiles` routes call this method after [stat], with a [range] inside the size of the file.
  Future<Checked<Stream<List<int>>>> read(String path, {ByteRange? range});
}

/// A [FileSource] that keeps the files in memory. Use it in tests, or for a few small files.
///
/// ```dart
/// final source = InMemoryFileSource({'index.html': utf8.encode('<h1>Notes</h1>')});
/// ```
final class InMemoryFileSource implements FileSource {
  /// Makes the source with the [files], by path. Each file has the time [modified].
  ///
  /// The entity tag of a file comes from the SHA-256 hash of its bytes.
  InMemoryFileSource(Map<String, List<int>> files, {DateTime? modified})
    : _files = {
        for (final MapEntry(key: path, value: bytes) in files.entries)
          path: (List<int>.unmodifiable(bytes), '"${sha256.convert(bytes).toString().substring(0, 32)}"'),
      },
      modified = (modified ?? DateTime.utc(2026)).toUtc();

  /// Makes the source with the text [files], by path, in UTF-8.
  factory InMemoryFileSource.text(Map<String, String> files, {DateTime? modified}) => .new({
    for (final MapEntry(key: path, value: text) in files.entries) path: utf8.encode(text),
  }, modified: modified);

  final Map<String, (List<int>, String)> _files;

  /// The time of the last change of each file.
  final DateTime modified;

  @override
  Future<Checked<FileInfo?>> stat(String path) async => Pass(switch (_files[path]) {
    (final bytes, final etag)? => FileInfo(size: bytes.length, modified: modified, etag: etag),
    null => null,
  });

  @override
  Future<Checked<Stream<List<int>>>> read(String path, {ByteRange? range}) async {
    final file = _files[path];
    if (file == null) return Fail(Issues.single(NotFound('file', path)));
    final bytes = file.$1;
    if (range == null) return Pass(Stream.value(bytes));
    if (range.start < 0 || range.end >= bytes.length || range.start > range.end) {
      return Fail(Issues.single(Unexpected(RangeError('The range $range is not in the file $path.'))));
    }
    return Pass(Stream.value(bytes.sublist(range.start, range.end + 1)));
  }

  @override
  String toString() => 'InMemoryFileSource(${_files.length} files)';
}
