/// Permissions for the user of the process only.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

/// Gives the [directory] permissions for the user of the process only.
///
/// - On POSIX, the mode is `0700`.
/// - On Windows, the directory gets no inherited access rule. The user of the process gets full control, and each
///   new file and directory in it gets the same rule.
///
/// If the change fails, gives a `Fail` with `Unexpected`. A client of a server sees only `cadence.internal`, and the
/// log gets the text. This function does not throw.
Future<Checked<void>> ownerOnlyDirectory(Directory directory) => Platform.isWindows
    ? _run('icacls', [directory.path, '/inheritance:r', '/grant:r', '${_windowsUser()}:(OI)(CI)F'])
    : _run('chmod', ['700', directory.path]);

/// Gives the [file] the mode `0600` on POSIX: the user of the process can read and write it, and no other user can.
///
/// On Windows, the file takes the rule of its directory from [ownerOnlyDirectory]. If the change fails, gives a
/// `Fail` with `Unexpected`. This function does not throw.
Future<Checked<void>> ownerOnlyFile(File file) =>
    Platform.isWindows ? .value(Checked.ok) : _run('chmod', ['600', file.path]);

/// The current user of Windows, with the domain if there is one.
String _windowsUser() {
  final environment = Platform.environment;
  final user = environment['USERNAME'] ?? '';
  return switch (environment['USERDOMAIN']) {
    final domain? when domain.isNotEmpty => '$domain\\$user',
    _ => user,
  };
}

/// Runs the [command] with the [arguments], and gives a `Fail` with `Unexpected` if it fails.
Future<Checked<void>> _run(String command, List<String> arguments) async {
  try {
    final result = await Process.run(command, arguments);
    if (result.exitCode == 0) return Checked.ok;
    // The error is internal: the client sees only `cadence.internal`, and the log gets the text.
    return Fail(Issues.single(Unexpected('$command ${arguments.first} failed: ${result.stderr}'.trim())));
  } on Object catch (error) {
    return Fail(Issues.single(Unexpected('$command did not run: $error')));
  }
}
