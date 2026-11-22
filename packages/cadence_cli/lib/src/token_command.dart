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
  static TokenOptions? parse(List<String> arguments) {
    String? subject;
    String? tenant;
    Duration? expiresIn;
    final scopes = <String>{};
    for (var i = 0; i < arguments.length; i++) {
      final argument = arguments[i];
      final equals = argument.indexOf('=');
      final name = equals < 0 ? argument : argument.substring(0, equals);
      final String value;
      if (equals >= 0) {
        value = argument.substring(equals + 1);
      } else if (i + 1 < arguments.length) {
        // The check above keeps the index in the range of the list.
        // ignore: avoid-unsafe-collection-methods
        value = arguments[++i];
      } else {
        return null;
      }
      if (value.isEmpty) return null;
      switch (name) {
        case '--sub' when subject == null:
          subject = value;
        case '--tenant' when tenant == null:
          tenant = value;
        case '--scope':
          scopes.addAll(value.split(' ').where((scope) => scope.isNotEmpty));
        case '--expires-in' when expiresIn == null:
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
          if (time > maxExpiresIn) return null;
          expiresIn = time;
        default:
          return null;
      }
    }
    if (subject == null) return null;
    return TokenOptions(subject: subject, scopes: scopes, tenant: tenant, expiresIn: expiresIn ?? _hour);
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
