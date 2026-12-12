/// The command `cadence token`.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'exit_codes.dart';
import 'local_issuer_seed.dart';

/// The options of `cadence token`.
final class TokenOptions {
  /// Makes the options.
  const TokenOptions({required this.subject, this.scopes = const {}, this.tenant, this.expiresIn = _hour});

  static const _hour = Duration(hours: 1);

  /// The `sub` of the token.
  final String subject;

  /// The scopes of the token.
  final Set<String> scopes;

  /// The tenant of the token, or `null`.
  final String? tenant;

  /// The time until the token expires.
  final Duration expiresIn;

  static final _duration = RegExp(r'^(\d+)(s|m|h|d)$');

  /// The longest time until a token expires: 365 days.
  static const maxExpiresIn = Duration(days: 365);

  /// Reads the options from the [arguments] of the command.
  ///
  /// The options are these:
  ///
  /// - `--sub <id>`, which is required;
  /// - `--scope <scope>`, zero or more times, or with scopes that a space separates;
  /// - `--tenant <id>`;
  /// - `--expires-in <time>`, for example `90s`, `30m`, `2h` or `7d`, to a maximum of [maxExpiresIn].
  ///
  /// Each option can also have the form `--name=value`. If an argument is not correct, gives `null`.
  static TokenOptions? tryParse(List<String> arguments) {
    final read = _read(arguments);
    final subject = read?.values['--sub'];
    if (read == null || subject == null) return null;
    return TokenOptions(
      subject: subject,
      scopes: read.scopes,
      tenant: read.values['--tenant'],
      expiresIn: _durationOf(read.values['--expires-in'] ?? '') ?? _hour,
    );
  }

  /// Reads the value of each option, and the scopes of each `--scope`.
  ///
  /// If an argument is not correct, gives `null`.
  static ({Map<String, String> values, Set<String> scopes})? _read(List<String> arguments) {
    final values = <String, String>{};
    final scopes = <String>{};
    var i = 0;
    while (i < arguments.length) {
      final argument = _argument(arguments, i);
      if (argument == null || !_accepts(values, argument.name, argument.value)) return null;
      if (argument.name == '--scope') {
        scopes.addAll(argument.value.split(' ').where((scope) => scope.isNotEmpty));
      } else {
        values[argument.name] = argument.value;
      }
      i += argument.used;
    }
    return (values: values, scopes: scopes);
  }

  /// Reads the option at the index [i] of the [arguments]: `--name=value`, or `--name value`.
  ///
  /// Gives the name, the value and the number of arguments that it read. If there is no value, or the value is
  /// empty, gives `null`.
  static ({String name, String value, int used})? _argument(List<String> arguments, int i) {
    final argument = arguments[i];
    final equals = argument.indexOf('=');
    final next = arguments.elementAtOrNull(i + 1);
    final read = equals >= 0
        ? (name: argument.substring(0, equals), value: argument.substring(equals + 1), used: 1)
        : next == null
        ? null
        : (name: argument, value: next, used: 2);
    return read == null || read.value.isEmpty ? null : read;
  }

  /// Gives whether the option [name] is known, and takes the [value]. Only `--scope` can occur more than one time.
  static bool _accepts(Map<String, String> values, String name, String value) => switch (name) {
    '--sub' || '--tenant' => !values.containsKey(name),
    '--scope' => true,
    '--expires-in' => !values.containsKey(name) && _durationOf(value) != null,
    _ => false,
  };

  /// Gives the time of the [value], for example `90s`, `30m`, `2h` or `7d`.
  ///
  /// If the value is not correct, or the time is longer than [maxExpiresIn], gives `null`.
  static Duration? _durationOf(String value) {
    final match = _duration.firstMatch(value);
    if (match == null) return null;
    // A count that is too large for a time gives `null`, as a value that is not correct does.
    final count = int.tryParse(match[1]!);
    if (count == null || count > maxExpiresIn.inSeconds) return null;
    final time = switch (match[2]) {
      's' => Duration(seconds: count),
      'm' => Duration(minutes: count),
      'h' => Duration(hours: count),
      _ => Duration(days: count),
    };
    return time > maxExpiresIn ? null : time;
  }
}

/// Runs `cadence token` with the [options] for the service in [directory], and gives the exit code.
///
/// Writes a token of the local issuer of `cadence dev --auth local` to [out]. If the service has no key for
/// the local issuer, the command makes the key. If the key cannot be read or written, writes the reason to [err],
/// and gives [exitProblem]. This method does not throw.
Future<int> token(
  TokenOptions options, {
  required Directory directory,
  required StringSink out,
  required StringSink err,
}) async {
  switch (await localIssuerSeed(directory)) {
    case Fail(:final issues):
      err.writeln('cadence token did not get the key of the local issuer.');
      for (final issue in issues) {
        if (issue.hint case Because(:final reason)) err.writeln(reason);
      }
      return exitProblem;
    case Pass(value: final seed):
      out.writeln(
        localIssuer(seed).token(
          sub: options.subject,
          scopes: options.scopes,
          tenant: options.tenant,
          expiresIn: options.expiresIn,
        ),
      );
      return exitOk;
  }
}
