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
  const OutboxOptions({required this.environment, this.failed = false, this.json = false, this.limit = _defaultLimit});

  /// Reads the options from [arguments]: `--env <name> [--failed] [--json] [--limit <n>]`. Gives `null` if they are
  /// not correct. The `--env` option is necessary. There is no default environment.
  static OutboxOptions? tryParse(List<String> arguments) {
    final values = _valuesOf(arguments);
    final environment = values?['--env'];
    if (values == null || environment == null) return null;
    return OutboxOptions(
      environment: environment,
      failed: values.containsKey('--failed'),
      json: values.containsKey('--json'),
      limit: int.parse(values['--limit'] ?? '$_defaultLimit'),
    );
  }

  /// The options that take no value.
  static const _flags = {'--failed', '--json'};

  /// Reads the value of each option. A flag has the value `''`.
  ///
  /// If an option is not known, occurs two times, or has no correct value, gives `null`.
  static Map<String, String>? _valuesOf(List<String> arguments) {
    final values = <String, String>{};
    var i = 0;
    while (i < arguments.length) {
      final option = arguments[i];
      final flag = _flags.contains(option);
      final value = flag ? '' : arguments.elementAtOrNull(i + 1);
      if (values.containsKey(option) || value == null || !_accepts(option, value)) return null;
      values[option] = value;
      i += flag ? 1 : 2;
    }
    return values;
  }

  /// Gives whether the [option] is known, and takes the [value].
  ///
  /// The environment must not be empty, and the limit is an integer of 1 or more.
  static bool _accepts(String option, String value) => switch (option) {
    '--env' => value.isNotEmpty,
    '--limit' => (int.tryParse(value) ?? 0) >= 1,
    '--failed' || '--json' => true,
    _ => false,
  };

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
///
/// If the environment is not in the [config], has no `outbox`, or has no credentials, gives a `Fail`.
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
  final records = await _recordsOf(err, store, options);
  if (records == null) return exitProblem;
  final oldest = options.failed || records.isEmpty ? null : records.first.recordedAt;
  final lag = oldest == null ? null : now().toUtc().difference(oldest);
  if (options.json) {
    out.writeln(_outboxJson(options, records, lag: lag));
  } else {
    _writeEntries(out, options, records, lag: lag);
  }
  return exitOk;
}

/// Reads the entries of the [store] that the [options] ask for.
///
/// If the store does not answer, writes the causes to [err] and gives `null`.
Future<List<OutboxRecord>?> _recordsOf(StringSink err, DynamoOutboxStore store, OutboxOptions options) async {
  switch (await store.inspect(failed: options.failed, limit: options.limit)) {
    case Pass(:final value):
      return value;
    case Fail(:final issues):
      err.writeln('cadence outbox: the outbox of ${options.environment} cannot be read.');
      for (final issue in issues) {
        if (issue.kind case UpstreamFailed(:final cause?)) err.writeln('  - ${issue.code}: $cause');
      }
      return null;
  }
}

/// Gives the JSON of the [records], with the environment, the kind of the entries and the [lag] in seconds.
String _outboxJson(OutboxOptions options, List<OutboxRecord> records, {Duration? lag}) =>
    const JsonEncoder.withIndent('  ').convert({
      'environment': options.environment,
      'failed': options.failed,
      'lagSeconds': ?lag?.inSeconds,
      'entries': [for (final record in records) record.toData()],
    });

/// Writes the [records] to [out], one line for each entry, after a title and the [lag].
void _writeEntries(StringSink out, OutboxOptions options, List<OutboxRecord> records, {Duration? lag}) {
  final kind = options.failed ? 'dead' : 'open';
  if (records.isEmpty) {
    out.writeln('The outbox of ${options.environment} has no $kind entries.');
    return;
  }
  final more = records.length == options.limit ? ' (the first ${options.limit}; use --limit for more)' : '';
  out.writeln('The $kind entries of the outbox of ${options.environment}$more:');
  if (lag != null) out.writeln('Lag: ${_duration(lag)}, from the oldest open entry.');
  for (final record in records) {
    out.writeln(_entryLine(record, failed: options.failed));
  }
}

/// Gives the line of the [record]. An entry that is not [failed] also has its due time.
String _entryLine(OutboxRecord record, {required bool failed}) => [
  '  ${record.effectId}  ${record.type}  ${record.endpoint}  ${record.status}',
  'attempts ${record.attempts}',
  'recorded ${record.recordedAt.toUtc().toIso8601String()}',
  if (!failed) 'due ${record.due.toUtc().toIso8601String()}',
  if (record.issues.isNotEmpty) 'issues ${record.issues.join(', ')}',
].join('  ');

String _duration(Duration duration) {
  if (duration.isNegative) return '0s';
  final hours = duration.inHours;
  final minutes = duration.inMinutes % Duration.minutesPerHour;
  final seconds = duration.inSeconds % Duration.secondsPerMinute;
  return [if (hours > 0) '${hours}h', if (hours > 0 || minutes > 0) '${minutes}m', '${seconds}s'].join(' ');
}

/// The number of entries that `cadence outbox` shows with no `--limit`.
const _defaultLimit = 50;
