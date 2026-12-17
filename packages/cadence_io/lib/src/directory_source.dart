/// The files of a folder on the disk, for `StaticFiles`.
library;

import 'dart:async';
import 'dart:io' as io;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A [FileSource] that reads the files of the folder [root].
///
/// The source finds the real path of each file. If the real path is not in the real path of [root], the source
/// gives `Pass(null)`, and `StaticFiles` gives `404`. Thus a link to a file outside the root does not give the file.
///
/// If [followLinks] is `false`, the source also gives `Pass(null)` for a path with a link in it, in the root too.
///
/// The source does not give a file if a name in its real path starts with `.`. On Windows, a short name such as
/// `ENV~1` or `GIT~1` thus does not give `.env` or the folder `.git`.
///
/// The entity tag of a file comes from its size and the time of its last change, for example `"2a-5f1c3e0b8d2a0"`.
/// The source does not read the bytes to make the tag. If the content of a file changes, its time also changes.
///
/// Each error of the file system gives a `Fail` with `Unexpected`, and `StaticFiles` gives `500`. This class does
/// not throw. An error after the start of a stream, for example a file that was removed, stops the stream.
final class DirectorySource implements FileSource {
  /// Makes the source of the folder [root]. The source does not read the disk before the first request.
  DirectorySource(this.root, {this.followLinks = false});

  /// The path of the folder.
  final String root;

  /// Whether a path can have a link in it. A link must always go to a file in the [root].
  final bool followLinks;

  /// The real path of the [root], after the first request that finds it.
  String? _realRoot;

  static final _separator = io.Platform.pathSeparator;

  /// Whether the file system ignores the case of letters. Windows and macOS ignore it by default.
  static final _ignoresCase = io.Platform.isWindows || io.Platform.isMacOS;

  @override
  Future<Checked<FileInfo?>> stat(String path) => Checked.guardAsync(() async {
    final real = await _resolve(path);
    if (real == null) return null;
    final stat = await io.File(real).stat();
    if (stat.type != io.FileSystemEntityType.file) return null;
    final modified = stat.modified.toUtc();
    return FileInfo(
      size: stat.size,
      modified: modified,
      etag: '"${stat.size.toRadixString(16)}-${modified.microsecondsSinceEpoch.toRadixString(16)}"',
    );
  });

  @override
  Future<Checked<Stream<List<int>>>> read(String path, {ByteRange? range}) async {
    final real = await Checked.guardAsync(() => _resolve(path));
    return switch (real) {
      Fail(:final issues) => Fail(issues),
      Pass(value: null) => Fail(Issues.single(NotFound('file', id: path))),
      Pass(value: final real?) => Pass(
        range == null ? io.File(real).openRead() : io.File(real).openRead(range.start, range.end + 1),
      ),
    };
  }

  /// Gives the real path of the file at [path], or `null` if the source must not read it.
  Future<String?> _resolve(String path) async {
    final segments = path.split('/');
    if (!segments.every(_safe)) return null;
    final rootReal = _realRoot ??= await io.Directory(root).resolveSymbolicLinks();
    var lexical = rootReal;
    for (final segment in segments) {
      lexical = '$lexical$_separator$segment';
      final type = await io.FileSystemEntity.type(lexical, followLinks: false);
      if (type == io.FileSystemEntityType.notFound) return null;
      if (type == io.FileSystemEntityType.link && !followLinks) return null;
    }
    final real = await io.File(lexical).resolveSymbolicLinks();
    final names = _namesIn(real, rootReal);
    return names != null && _visible(names, segments) ? real : null;
  }

  /// Gives the names of the folders and the file of [real] below [rootReal]. If [real] is not in [rootReal], gives
  /// `null`.
  static List<String>? _namesIn(String real, String rootReal) {
    final prefix = rootReal.endsWith(_separator) ? rootReal : '$rootReal$_separator';
    final inside = _ignoresCase ? real.toLowerCase().startsWith(prefix.toLowerCase()) : real.startsWith(prefix);
    return inside ? real.substring(prefix.length).split(_separator) : null;
  }

  /// Whether the source can give the file with the real [names] for the [segments] of the request.
  ///
  /// No real name can start with `.`. On Windows, a short name such as `ENV~1` gives the file `.env`. Thus, if the
  /// path cannot have a link, each real name must also be the same as its segment.
  bool _visible(List<String> names, List<String> segments) =>
      !names.any((name) => name.startsWith('.')) && (followLinks || !io.Platform.isWindows || _same(names, segments));

  /// Whether the [names] are the [segments], with no difference of case.
  static bool _same(List<String> names, List<String> segments) =>
      names.length == segments.length &&
      Iterable<int>.generate(names.length).every((i) => names[i].toLowerCase() == segments[i].toLowerCase());

  /// Whether the source can use [segment] as a name: not empty, no `.` at the start, and no separator.
  ///
  /// The source also refuses `:`, because Windows uses it for a drive and for a stream of a file. It refuses a `.` or
  /// a space at the end, because Windows removes them and gives another file.
  static bool _safe(String segment) =>
      segment.isNotEmpty &&
      !segment.startsWith('.') &&
      !segment.endsWith('.') &&
      !segment.endsWith(' ') &&
      !segment.contains('/') &&
      !segment.contains(r'\') &&
      !segment.contains(':') &&
      !segment.codeUnits.any((unit) => unit < 0x20 || unit == 0x7f);

  @override
  String toString() => 'DirectorySource($root)';
}
