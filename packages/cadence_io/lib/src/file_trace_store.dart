/// The trace store on the local disk.
library;

import 'dart:convert';
import 'dart:io' as io;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// Keeps each trace in a JSON file in the [directory], for a local server.
///
/// The name of each file starts with a sequence number, so the most recent traces have the highest names. The
/// store writes a file to a temporary name first, and then renames it. Thus a reader does not see half a trace.
///
/// When the store has more than [maxTraces] files, a new trace removes the oldest files. A file that is not a trace
/// is not in the result of [recent]. Each method gives a `Fail` with `Unexpected` for an error of the file system.
/// This class does not throw.
///
/// The core package `cadence` has no `dart:io`, so this store is in `cadence_shelf`, as `LogOutputs.file` is.
final class FileTraceStore implements TraceStore {
  /// Makes the store in the [directory]. The store makes the directory at the first [save].
  FileTraceStore(String directory, {this.maxTraces = 10000}) : directory = io.Directory(directory);

  /// The directory of the files.
  final io.Directory directory;

  /// The maximum number of trace files.
  final int maxTraces;

  int _sequence = 0;

  /// Gives the end of the file name for [requestId]: the base64url text of its UTF-8 bytes.
  static String _suffix(String requestId) => '-${base64Url.encode(utf8.encode(requestId)).replaceAll('=', '')}.json';

  // Gives the trace files, sorted from the oldest to the most recent.
  Future<List<io.File>> _files() async {
    if (!await directory.exists()) return const [];
    final files = [
      await for (final entity in directory.list())
        if (entity is io.File && entity.path.endsWith('.json')) entity,
    ];
    return files..sort((a, b) => _name(a).compareTo(_name(b)));
  }

  static String _name(io.File file) => file.uri.pathSegments.last;

  @override
  Future<Checked<void>> save(StoredTrace trace) => Checked.guardAsync(() async {
    await directory.create(recursive: true);
    final suffix = _suffix(trace.requestId);
    final files = await _files();
    _continueSequence(files);
    for (final old in files.where((file) => _name(file).endsWith(suffix))) {
      await old.delete();
    }
    _sequence++;
    final name = '${'$_sequence'.padLeft(12, '0')}$suffix';
    final temporary = io.File('${directory.path}${io.Platform.pathSeparator}$name.tmp');
    await temporary.writeAsString(jsonEncode(trace.data), flush: true);
    await temporary.rename('${directory.path}${io.Platform.pathSeparator}$name');
    await _deleteOldest();
  });

  /// Continues the sequence of the [files], also after a restart of the process.
  void _continueSequence(List<io.File> files) {
    if (files.isEmpty) return;
    final last = int.tryParse(_name(files.last).split('-').first) ?? 0;
    if (last >= _sequence) _sequence = last;
  }

  /// Deletes the oldest files, so that the directory keeps at most [maxTraces] traces.
  Future<void> _deleteOldest() async {
    final kept = await _files();
    for (final oldest in kept.take(kept.length > maxTraces ? kept.length - maxTraces : 0)) {
      await oldest.delete();
    }
  }

  @override
  Future<Checked<StoredTrace?>> find(String requestId) => Checked.guardAsync(() async {
    final suffix = _suffix(requestId);
    for (final file in (await _files()).reversed) {
      if (_name(file).endsWith(suffix)) return _read(file);
    }
    return null;
  });

  @override
  Future<Checked<List<StoredTrace>>> recent({int limit = 50}) => Checked.guardAsync(() async {
    final traces = <StoredTrace>[];
    for (final file in (await _files()).reversed) {
      if (traces.length >= limit) break;
      if (await _read(file) case final trace?) traces.add(trace);
    }
    return traces;
  });

  // Gives the trace in [file], or `null` if the file is not a trace.
  static Future<StoredTrace?> _read(io.File file) async {
    try {
      return StoredTrace.fromData(jsonDecode(await file.readAsString())).valueOrNull;
    } on FormatException {
      return null;
    }
  }

  @override
  String toString() => 'FileTraceStore(${directory.path})';
}
