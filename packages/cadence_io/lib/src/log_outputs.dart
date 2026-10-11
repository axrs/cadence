/// The log outputs that need `dart:io`: the standard output, the standard error and a file.
library;

import 'dart:io' as io;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The log outputs of a process: the standard output, the standard error and a file.
///
/// The package `cadence` imports no `dart:io`, so these outputs are here. Give them to `LogPolicy`:
///
/// ```dart
/// final file = LogOutputs.file('logs/shop.jsonl');
/// LogPolicy(outputs: [
///   LogOutputs.stdout(),
///   LogOutputs.stderr(format: LogFormat.text, minLevel: LogLevel.warn),
///   ?file.valueOrNull,
/// ])
/// ```
abstract final class LogOutputs {
  /// Writes each line to the standard output. The defaults are the same as in `LogOutput`: JSONL at `info`.
  static LogOutput stdout({LogFormat format = LogFormat.jsonl, LogLevel minLevel = LogLevel.info}) =>
      LogOutput(write: _stdout, format: format, minLevel: minLevel);

  /// Writes each line to the standard error. The defaults are the same as in `LogOutput`: JSONL at `info`.
  static LogOutput stderr({LogFormat format = LogFormat.jsonl, LogLevel minLevel = LogLevel.info}) =>
      LogOutput(write: _stderr, format: format, minLevel: minLevel);

  /// Adds each line to the end of the file at [path]. The defaults are the same as in `LogOutput`: JSONL at `info`.
  ///
  /// The function makes the file and its folders if they are not there. For each line, the output opens the file,
  /// adds the line and closes the file. Thus the output keeps no open file, and a line is not lost if the process
  /// stops. If the file does not open, the result is a `Fail` with `Unexpected` at `path`. This function does not
  /// throw.
  ///
  /// The output does not rotate the file. Use the tools of the platform, for example `logrotate`.
  static Checked<LogOutput> file(
    String path, {
    LogFormat format = LogFormat.jsonl,
    LogLevel minLevel = LogLevel.info,
  }) {
    final file = io.File(path);
    try {
      file.createSync(recursive: true);
      file.openSync(mode: io.FileMode.append).closeSync();
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace), at: IssuePath.root / 'path'));
    }
    return Pass(
      LogOutput(
        write: (line) => file.writeAsStringSync('$line\n', mode: io.FileMode.append, flush: true),
        format: format,
        minLevel: minLevel,
      ),
    );
  }

  static void _stdout(String line) => io.stdout.writeln(line);

  static void _stderr(String line) => io.stderr.writeln(line);
}
