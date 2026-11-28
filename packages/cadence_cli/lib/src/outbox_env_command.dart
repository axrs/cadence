/// The command `cadence outbox --env`. It shows the outbox of a deployed environment.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'cadence_config.dart';
import 'exit_codes.dart';

/// The options of `cadence outbox`.
final class OutboxOptions {
  /// Makes the options.
  const OutboxOptions({required this.environment, this.failed = false, this.json = false, this.limit = 50});

  /// Reads the options from [arguments]: `--env <name> [--failed] [--json] [--limit <n>]`. Gives `null` if they are
  /// not correct. The `--env` option is necessary. There is no default environment.
  static OutboxOptions? parse(List<String> arguments) {
    String? environment;
    int? limit;
    var failed = false;
    var json = false;
    for (var i = 0; i < arguments.length; i++) {
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      String? next() => i + 1 < arguments.length ? arguments[++i] : null;
      switch (arguments[i]) {
        case '--env' when environment == null:
          environment = next();
          if (environment == null || environment.isEmpty) return null;
        case '--failed' when !failed:
          failed = true;
        case '--json' when !json:
          json = true;
        case '--limit' when limit == null:
          limit = int.tryParse(next() ?? '');
          if (limit == null || limit < 1) return null;
        case _:
          return null;
      }
    }
    if (environment == null) return null;
    return OutboxOptions(environment: environment, failed: failed, json: json, limit: limit ?? 50);
  }

  /// The name of the environment in `cadence.yaml`.
  final String environment;

  /// Whether the command shows the dead entries, not the open entries.
  final bool failed;

  /// Whether the command writes JSON.
  final bool json;

  /// The most entries to show.
  final int limit;
}

/// Gives the outbox store of the environment [name] in the [config].
///
/// The environment has an `outbox` setting: the name of the DynamoDB table of the outbox. The credentials come from
/// the variables of the AWS SDKs in [environment], and the `region` of the environment replaces `AWS_REGION`.
Checked<DynamoOutboxStore> environmentOutbox(CadenceConfig config, String name, {Map<String, String>? environment}) {
  final settings = config.environments[name];
  final table = settings?['outbox'];
  if (settings == null || table == null || table.isEmpty) {
    final at = IssuePath.root / 'environments' / name;
    return Fail(
      Issues.single(
        const Required(),
        at: settings == null ? at : at / 'outbox',
        hint: Because('The environment $name needs outbox: the name of the DynamoDB table of the outbox.'),
      ),
    );
  }
  final values = {...(environment ?? Platform.environment), 'AWS_REGION': ?settings['region']};
  return switch (DynamoDbClient.fromEnvironment(environment: values)) {
    Pass(value: final client) => Pass(DynamoOutboxStore(client: client, table: table)),
    Fail(:final issues) => Fail(issues),
  };
}

/// Runs `cadence outbox --env <name>` on the [store], and gives the exit code.
///
/// The command writes the open entries, oldest first, and the lag: the age of the oldest open entry at [now]. With
/// `--failed`, it writes the dead entries and the codes of their issues. The exit code is [exitOk] if the store
/// answered, else [exitProblem]. This method does not throw.
Future<int> showOutbox(
  OutboxOptions options,
  DynamoOutboxStore store, {
  required StringSink out,
  required StringSink err,
  DateTime Function() now = DateTime.now,
}) async {
  final List<OutboxRecord> records;
  switch (await store.inspect(failed: options.failed, limit: options.limit)) {
    case Fail(:final issues):
      err.writeln('cadence outbox: the outbox of ${options.environment} cannot be read.');
      for (final issue in issues) {
        if (issue.kind case UpstreamFailed(:final cause?)) err.writeln('  - ${issue.code}: $cause');
      }
      return exitProblem;
    case Pass(:final value):
      records = value;
  }
  final oldest = options.failed || records.isEmpty ? null : records.first.recordedAt;
  final lag = oldest == null ? null : now().toUtc().difference(oldest);
  if (options.json) {
    out.writeln(
      const JsonEncoder.withIndent('  ').convert({
        'environment': options.environment,
        'failed': options.failed,
        'lagSeconds': ?lag?.inSeconds,
        'entries': [for (final record in records) record.toData()],
      }),
    );
    return exitOk;
  }
  final kind = options.failed ? 'dead' : 'open';
  if (records.isEmpty) {
    out.writeln('The outbox of ${options.environment} has no $kind entries.');
    return exitOk;
  }
  final more = records.length == options.limit ? ' (the first ${options.limit}; use --limit for more)' : '';
  out.writeln('The $kind entries of the outbox of ${options.environment}$more:');
  if (lag != null) out.writeln('Lag: ${_duration(lag)}, from the oldest open entry.');
  for (final record in records) {
    out.writeln(
      [
        '  ${record.effectId}  ${record.type}  ${record.endpoint}  ${record.status}',
        'attempts ${record.attempts}',
        'recorded ${record.recordedAt.toUtc().toIso8601String()}',
        if (!options.failed) 'due ${record.due.toUtc().toIso8601String()}',
        if (record.issues.isNotEmpty) 'issues ${record.issues.join(', ')}',
      ].join('  '),
    );
  }
  return exitOk;
}

String _duration(Duration duration) {
  if (duration.isNegative) return '0s';
  final hours = duration.inHours;
  final minutes = duration.inMinutes % 60;
  final seconds = duration.inSeconds % 60;
  return [if (hours > 0) '${hours}h', if (hours > 0 || minutes > 0) '${minutes}m', '${seconds}s'].join(' ');
}
