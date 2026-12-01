/// Finds the `dart` program that the command starts, so that no shell reads the arguments.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:path/path.dart' as p;

/// The `dart` program that the command starts.
///
/// If [shell] is `false`, the command gives the arguments to the program as a list, and no shell reads them. If
/// [shell] is `true`, `cmd.exe` reads the command line. This is the last choice on Windows, when the `PATH` has only
/// a batch file for `dart`.
final class DartProgram {
  /// Makes the program at [path].
  const DartProgram(this.path, {this.shell = false});

  /// The characters that `cmd.exe` reads as a part of a command, and not as a part of an argument.
  static const shellCharacters = ['&', '|', '<', '>', '^', '%', '"'];

  /// The path of the program, or `dart` if the shell finds the program.
  final String path;

  /// If `true`, the program runs through `cmd.exe`.
  final bool shell;

  /// Gives `Pass` if the program can safely get each of the [arguments].
  ///
  /// If [shell] is `true` and an argument has a character of [shellCharacters], gives `Fail` with `Unavailable`. The
  /// hint names the argument. Thus the shell never runs a part of an argument as a command.
  Checked<void> check(List<String> arguments) {
    if (!shell) return .ok;
    for (final argument in arguments) {
      if (shellCharacters.any(argument.contains)) {
        return Fail(
          Issues.single(
            const Unavailable(),
            hint: Because(
              'The argument "$argument" has a character that cmd.exe reads as a command. '
              'Rename the folder, or set the variable DART to the path of dart.exe.',
            ),
          ),
        );
      }
    }
    return .ok;
  }

  @override
  String toString() => shell ? 'DartProgram($path, through cmd.exe)' : 'DartProgram($path)';
}

/// Finds the `dart` program.
///
/// The steps are, in this sequence:
///
/// 1. If this process is `dart` or `dart.exe` ([resolvedExecutable]), use it.
/// 2. If the variable `DART` of the [environment] names a file that exists, use it.
/// 3. Look in each folder of the `PATH` for the program: `dart.exe` on Windows, `dart` on other systems. On Windows,
///    if the folder has only `dart.bat`, use the `dart.exe` of the SDK that the batch file starts:
///    `cache\dart-sdk\bin\dart.exe` for Flutter.
/// 4. On other systems, use `dart`. The system finds it on the `PATH` with no shell.
/// 5. On Windows, if the `PATH` has a batch file for `dart`, use the shell. [DartProgram.check] then refuses an
///    argument that the shell can read as a command.
///
/// If no step finds the program, gives `Fail` with `Unavailable`. This function does not throw.
Checked<DartProgram> findDart({
  String? resolvedExecutable,
  Map<String, String>? environment,
  bool? windows,
  bool Function(String path)? exists,
}) {
  final onWindows = windows ?? Platform.isWindows;
  final variables = environment ?? Platform.environment;
  final isFile = exists ?? (path) => File(path).existsSync();
  final executable = resolvedExecutable ?? Platform.resolvedExecutable;
  final name = (onWindows ? p.windows : p.posix).basename(executable).toLowerCase();
  if (name == 'dart' || name == 'dart.exe') return Pass(DartProgram(executable));
  if (variables['DART'] case final named? when named.isNotEmpty && isFile(named)) return Pass(DartProgram(named));
  final path = _variable(variables, 'PATH', windows: onWindows) ?? '';
  return _searchPath(path.split(onWindows ? ';' : ':'), windows: onWindows, isFile: isFile);
}

/// Looks for the Dart program in each of the [folders] of the `PATH`, as steps 3 to 5 of [findDart] tell.
Checked<DartProgram> _searchPath(
  List<String> folders, {
  required bool windows,
  required bool Function(String path) isFile,
}) {
  final separator = windows ? r'\' : '/';
  var batch = false;
  for (final folder in folders.where((folder) => folder.isNotEmpty)) {
    final base = folder.endsWith(separator) || folder.endsWith('/') ? folder : '$folder$separator';
    final (:program, batch: hasBatch) = _inFolder(base, windows: windows, isFile: isFile);
    if (program != null) return Pass(program);
    batch = batch || hasBatch;
  }
  if (!windows) return const Pass(DartProgram('dart'));
  if (batch) return const Pass(DartProgram('dart', shell: true));
  return _noDart;
}

/// Looks for the Dart program in the folder [base], which ends with a separator.
///
/// On Windows, a folder with only a batch file for `dart` gives the `dart.exe` of its SDK. If the SDK has no
/// `dart.exe`, the result has no program, and `batch` is `true`.
({DartProgram? program, bool batch}) _inFolder(
  String base, {
  required bool windows,
  required bool Function(String path) isFile,
}) {
  final program = '$base${windows ? 'dart.exe' : 'dart'}';
  if (isFile(program)) return (program: DartProgram(program), batch: false);
  if (!windows || !(isFile('${base}dart.bat') || isFile('${base}dart.cmd'))) return (program: null, batch: false);
  final sdk = '$base${['cache', 'dart-sdk', 'bin', 'dart.exe'].join(r'\')}';
  return isFile(sdk) ? (program: DartProgram(sdk), batch: false) : (program: null, batch: true);
}

/// The result of [findDart] if the `PATH` of Windows has no Dart program.
final Checked<DartProgram> _noDart = Fail(
  Issues.single(
    const Unavailable(),
    hint: const Because(
      'The PATH has no dart. Install the Dart SDK, or set the variable DART to the path of dart.exe.',
    ),
  ),
);

/// The value of the variable [name]. On Windows, the names of variables do not use case.
String? _variable(Map<String, String> variables, String name, {required bool windows}) {
  if (variables[name] case final value?) return value;
  if (!windows) return null;
  for (final MapEntry(:key, :value) in variables.entries) {
    if (key.toUpperCase() == name) return value;
  }
  return null;
}
