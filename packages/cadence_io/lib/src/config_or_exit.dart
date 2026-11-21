/// The stop of the start of a server with a bad configuration.
library;

import 'dart:io' as io;

import 'package:cadence_contract/cadence_contract.dart';

import 'runtime_start.dart';

/// The exit code of a bad configuration, `EX_CONFIG` of `sysexits.h`. It is the same value as [exitConfig].
const configExitCode = exitConfig;

/// Gives the configuration of a `Pass`. On a `Fail`, writes each issue to [errors] and stops the process.
///
/// Call it in `main`, before the server starts, with the result of `loadConfig` or `ConfigContract.parse`. The exit
/// code is [configExitCode]. A secret field does not show its value in an issue. The default [errors] is `stderr`.
///
/// ```dart
/// final config = configOrExit(ShopConfig.contract.parse(Platform.environment));
/// ```
T configOrExit<T>(Checked<T> config, {StringSink? errors, Never Function(int code) exit = io.exit}) {
  switch (config) {
    case Pass(:final value):
      return value;
    case Fail(:final issues):
      final out = errors ?? io.stderr;
      out.writeln('The configuration is not correct. Issues: ${issues.length}.');
      for (final issue in issues) {
        out.writeln('  - ${issue.describe()}');
      }
      exit(configExitCode);
  }
}
