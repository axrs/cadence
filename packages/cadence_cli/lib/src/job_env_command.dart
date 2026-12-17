/// The commands `cadence job retry` and `cadence job discard`. They move the dead jobs of a deployed environment.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'cadence_config.dart';
import 'exit_codes.dart';
import 'job_enqueue_command.dart' show nameEndOf;

/// The options of `cadence job enqueue`, `cadence job retry` and `cadence job discard`.
final class JobEnvOptions {
  /// Makes the options.
  const JobEnvOptions({required this.action, required this.jobId, required this.environment, this.reason, this.input});

  /// Reads the options from [arguments], after `job`, or gives `null` if they are not correct.
  ///
  /// - `enqueue <Job> --input <input> --env <name>`
  /// - `retry <jobId> --env <name>`
  /// - `discard <jobId> --reason <text> --env <name>`
  ///
  /// The `--env` option is necessary. There is no default environment. A discard needs a reason, and an enqueue
  /// needs the input.
  static JobEnvOptions? tryParse(List<String> arguments) {
    final read = _read(arguments);
    final environment = read?.values['--env'];
    if (read == null || environment == null) return null;
    return _actionOf(
      read.positional,
      environment: environment,
      reason: read.values['--reason'],
      input: read.values['--input'],
    );
  }

  /// Reads the positional arguments and the value of each option.
  ///
  /// If an option is not known, occurs two times, or has no correct value, gives `null`.
  static ({List<String> positional, Map<String, String> values})? _read(List<String> arguments) {
    final positional = <String>[];
    final values = <String, String>{};
    var i = 0;
    while (i < arguments.length) {
      final argument = arguments[i];
      if (!argument.startsWith('-')) {
        positional.add(argument);
        i += 1;
        continue;
      }
      final value = arguments.elementAtOrNull(i + 1);
      if (values.containsKey(argument) || value == null || !_accepts(argument, value)) return null;
      values[argument] = value;
      i += 2;
    }
    return (positional: positional, values: values);
  }

  /// Gives whether the [option] is known, and takes the [value].
  ///
  /// The environment must not be empty, and the reason must not be blank.
  static bool _accepts(String option, String value) => switch (option) {
    '--env' => value.isNotEmpty,
    '--reason' => value.trim().isNotEmpty,
    '--input' => true,
    _ => false,
  };

  /// Makes the options of the action in the [positional] arguments. Gives `null` if they are not correct.
  ///
  /// An enqueue needs the [input], and a discard needs the [reason]. Only an enqueue takes an input.
  static JobEnvOptions? _actionOf(
    List<String> positional, {
    required String environment,
    String? reason,
    String? input,
  }) => switch (positional) {
    ['enqueue', final job] when input != null && reason == null => JobEnvOptions(
      action: 'enqueue',
      jobId: job,
      environment: environment,
      input: input,
    ),
    _ when input != null => null,
    ['retry', final jobId] when reason == null => JobEnvOptions(
      action: 'retry',
      jobId: jobId,
      environment: environment,
    ),
    ['discard', final jobId] when reason != null => JobEnvOptions(
      action: 'discard',
      jobId: jobId,
      environment: environment,
      reason: reason,
    ),
    _ => null,
  };

  /// `enqueue`, `retry` or `discard`.
  final String action;

  /// The id of the dead job, or the name of the job to enqueue.
  final String jobId;

  /// The name of the environment in `cadence.yaml`.
  final String environment;

  /// The reason of a discard.
  final String? reason;

  /// The input of an enqueue, as JSON text.
  final String? input;
}

/// The prefix and the suffix of the names of the queues of an environment. The suffix can be the empty text.
typedef QueueNames = ({String prefix, String suffix});

/// Gives the SQS client and the names of the queues of the environment [name] in the [config].
///
/// The environment has a `queues` setting: the prefix of the queue names, as `cadence infra export` names them. A
/// job queue is `<prefix>-<queue>`, and its dead-letter queue is `<prefix>-<queue>-dead`. If the environment has a
/// `suffix` setting, each name ends with `-<suffix>`, for example `<prefix>-<queue>-dead-<suffix>`. The credentials come from
/// the variables of the AWS SDKs in [environment], and the `region` of the environment replaces `AWS_REGION`.
///
/// If the environment is not in the [config], has no `queues`, or has no credentials, gives a `Fail`.
Checked<(SqsClient, QueueNames)> environmentQueues(
  CadenceConfig config,
  String name, {
  Map<String, String>? environment,
}) {
  final settings = config.environments[name];
  final prefix = settings?['queues'];
  if (settings == null || prefix == null || prefix.isEmpty) {
    final at = IssuePath.root / 'environments' / name;
    return Fail(
      Issues.single(
        const Required(),
        at: settings == null ? at : at / 'queues',
        hint: Because('The environment $name needs queues: the prefix of the queue names, for example shop-prod.'),
      ),
    );
  }
  final values = {...(environment ?? Platform.environment), 'AWS_REGION': ?settings['region']};
  return switch (SqsClient.fromEnvironment(environment: values)) {
    Pass(value: final client) => Pass((client, (prefix: prefix, suffix: settings['suffix'] ?? ''))),
    Fail(:final issues) => Fail(issues),
  };
}

/// Runs `cadence job retry` or `cadence job discard` on the queues of the environment, and gives the exit code.
///
/// The command looks in each dead-letter queue of the [queues] for the message of the job. A retry sends the
/// message again to the job queue, with a new count of attempts, and then deletes it from the dead-letter queue. A
/// discard deletes it and writes the reason to [out]. The command makes each other message that it read visible
/// again at once.
///
/// The exit code is [exitOk] if the command found and moved the job. Else it is [exitProblem]. This method does not
/// throw.
Future<int> moveDeadJob(
  JobEnvOptions options,
  SqsClient client,
  QueueNames queues, {
  required StringSink out,
  required StringSink err,
}) async {
  final listed = await client('ListQueues', {'QueueNamePrefix': queues.prefix, 'MaxResults': 1000});
  if (listed case Fail(:final issues)) {
    return _failed(err, 'the queues of ${options.environment} cannot be read', issues);
  }
  final move = _DeadMove(options, client, suffix: queues.suffix, out: out, err: err);
  for (final dead in _deadQueues(listed.valueOrNull, queues)) {
    if (await move.inQueue(dead) case final code?) return code;
  }
  err.writeln('cadence job: no dead-letter queue of ${options.environment} has the job ${options.jobId}.');
  return exitProblem;
}

/// Gives the URLs of the dead-letter queues with the names of [queues] in the [listed] queues.
List<String> _deadQueues(Map<String, Object?>? listed, QueueNames queues) => [
  for (final url in (listed?['QueueUrls'] as List<Object?>?) ?? const [])
    if (url is String && _isDead(Uri.parse(url).pathSegments.last, queues)) url,
];

/// Whether [name] is the name of a dead-letter queue of the [queues].
bool _isDead(String name, QueueNames queues) =>
    name.startsWith('${queues.prefix}-') && name.endsWith('-dead${nameEndOf(queues.suffix)}');

/// The steps that move one dead job: find it in a dead-letter queue, then retry it or discard it.
final class _DeadMove {
  _DeadMove(this.options, this.client, {required this.suffix, required this.out, required this.err});

  /// The options of the command.
  final JobEnvOptions options;

  /// The client of the queues.
  final SqsClient client;

  /// The suffix of the names of the queues, or the empty text.
  final String suffix;

  /// The normal output.
  final StringSink out;

  /// The output of the errors.
  final StringSink err;

  /// Moves the job if the queue [dead] has it, and gives the exit code. If the queue does not have it, gives `null`.
  ///
  /// The function releases each other message that it read.
  Future<int?> inQueue(String dead) async {
    final read = <SqsMessage>[];
    try {
      return switch (await _find(dead, read)) {
        Fail(:final issues) => _failed(err, 'the queue $dead cannot be read', issues),
        Pass(value: null) => null,
        Pass(value: final found?) => await _move(dead, found),
      };
    } finally {
      for (final message in read) {
        await client.release(dead, message.receiptHandle);
      }
    }
  }

  /// Reads the queue [dead] until it finds the job, or the queue is empty. Adds each other message to [read].
  Future<Checked<SqsMessage?>> _find(String dead, List<SqsMessage> read) async {
    while (true) {
      // Wait for one second, so SQS reads all its servers. Else an empty result does not tell that the queue is empty.
      final received = await client.receive(
        dead,
        visibility: const Duration(seconds: 60),
        wait: const Duration(seconds: 1),
      );
      if (received case Fail(:final issues)) return Fail(issues);
      final messages = received.valueOrNull!;
      if (messages.isEmpty) return const Pass(null);
      final found = messages.where((message) => _jobIdOf(message.body) == options.jobId).firstOrNull;
      read.addAll(messages.where((message) => !identical(message, found)));
      if (found != null) return Pass(found);
    }
  }

  /// Retries or discards the [found] job of the queue [dead], as the options ask, and gives the exit code.
  Future<int> _move(String dead, SqsMessage found) async {
    if (options.action == 'retry') {
      final end = nameEndOf(suffix);
      final queue = '${dead.substring(0, dead.length - '-dead$end'.length)}$end';
      if (await client.send(queue, found.body) case Fail(:final issues)) {
        await client.release(dead, found.receiptHandle);
        return _failed(err, 'the job ${options.jobId} did not go back to $queue', issues);
      }
    }
    if (await client.delete(dead, found.receiptHandle) case Fail(:final issues)) {
      return _failed(err, 'the job ${options.jobId} is still in $dead', issues);
    }
    out.writeln(
      options.action == 'retry'
          ? 'cadence job: the job ${options.jobId} is in the queue again, with a new count of attempts.'
          : 'cadence job: the job ${options.jobId} is discarded. Reason: ${options.reason ?? 'none given'}',
    );
    return exitOk;
  }
}

/// Gives the `jobId` of the message [body], or `null`.
String? _jobIdOf(String body) {
  try {
    return switch (jsonDecode(body)) {
      {'jobId': final String id} => id,
      _ => null,
    };
  } on FormatException {
    return null;
  }
}

int _failed(StringSink err, String what, Issues issues) {
  err.writeln('cadence job: $what.');
  for (final issue in issues) {
    if (issue.kind case UpstreamFailed(:final cause?)) err.writeln('  - ${issue.code}: $cause');
  }
  return exitProblem;
}
