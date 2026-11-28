/// The commands `cadence job retry` and `cadence job discard`. They move the dead jobs of a deployed environment.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'cadence_config.dart';
import 'exit_codes.dart';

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
  static JobEnvOptions? parse(List<String> arguments) {
    final positional = <String>[];
    String? environment;
    String? reason;
    String? input;
    for (var i = 0; i < arguments.length; i++) {
      final argument = arguments[i];
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      String? next() => i + 1 < arguments.length ? arguments[++i] : null;
      switch (argument) {
        case '--env' when environment == null:
          environment = next();
          if (environment == null || environment.isEmpty) return null;
        case '--input' when input == null:
          input = next();
          if (input == null) return null;
        case '--reason' when reason == null:
          reason = next();
          if (reason == null || reason.trim().isEmpty) return null;
        case _ when argument.startsWith('-'):
          return null;
        default:
          positional.add(argument);
      }
    }
    if (environment == null) return null;
    return switch (positional) {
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
  }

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

/// Gives the SQS client and the queue prefix of the environment [name] in the [config].
///
/// The environment has a `queues` setting: the prefix of the queue names, as `cadence infra export` names them. A
/// job queue is `<prefix>-<queue>`, and its dead-letter queue is `<prefix>-<queue>-dead`. The credentials come from
/// the variables of the AWS SDKs in [environment], and the `region` of the environment replaces `AWS_REGION`.
Checked<(SqsClient, String)> environmentQueues(CadenceConfig config, String name, {Map<String, String>? environment}) {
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
    Pass(value: final client) => Pass((client, prefix)),
    Fail(:final issues) => Fail(issues),
  };
}

/// Runs `cadence job retry` or `cadence job discard` on the queues of the environment, and gives the exit code.
///
/// The command looks in each dead-letter queue of the [prefix] for the message of the job. A retry sends the
/// message again to the job queue, with a new count of attempts, and then deletes it from the dead-letter queue. A
/// discard deletes it and writes the reason to [out]. The command makes each other message that it read visible
/// again at once.
///
/// The exit code is [exitOk] if the command found and moved the job. Else it is [exitProblem]. This method does not
/// throw.
Future<int> moveDeadJob(
  JobEnvOptions options,
  SqsClient client,
  String prefix, {
  required StringSink out,
  required StringSink err,
}) async {
  final listed = await client('ListQueues', {'QueueNamePrefix': prefix, 'MaxResults': 1000});
  if (listed case Fail(:final issues)) {
    return _failed(err, 'the queues of ${options.environment} cannot be read', issues);
  }
  final deadQueues = [
    for (final url in (listed.valueOrNull?['QueueUrls'] as List<Object?>?) ?? const [])
      if (url is String && url.endsWith('-dead') && Uri.parse(url).pathSegments.last.startsWith('$prefix-')) url,
  ];
  for (final dead in deadQueues) {
    final read = <SqsMessage>[];
    SqsMessage? found;
    try {
      while (found == null) {
        // Wait for one second, so SQS reads all its servers. Else an empty result does not tell that the queue is
        // empty.
        final received = await client.receive(
          dead,
          visibility: const Duration(seconds: 60),
          wait: const Duration(seconds: 1),
        );
        if (received case Fail(:final issues)) return _failed(err, 'the queue $dead cannot be read', issues);
        final messages = received.valueOrNull!;
        if (messages.isEmpty) break;
        for (final message in messages) {
          if (found == null && _jobIdOf(message.body) == options.jobId) {
            found = message;
          } else {
            read.add(message);
          }
        }
      }
      if (found == null) continue;
      if (options.action == 'retry') {
        final queue = dead.substring(0, dead.length - '-dead'.length);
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
    } finally {
      for (final message in read) {
        await client.release(dead, message.receiptHandle);
      }
    }
  }
  err.writeln('cadence job: no dead-letter queue of ${options.environment} has the job ${options.jobId}.');
  return exitProblem;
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
