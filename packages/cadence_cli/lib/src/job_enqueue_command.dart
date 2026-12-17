/// The command `cadence job enqueue --env`. It sends a job to a queue of a deployed environment.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart' show SqsJobMessage;

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
import 'runner_result.dart';

/// Gives the source of the runner that checks the [input] of the job [name] with its contract.
///
/// The runner builds the app with the tooling root. Its result has `job`, with the `name`, the `queue` and the
/// `input` as the contract encodes it, or `refused`, with the issues.
String enqueueRunnerSource(CadenceConfig config, String name, String input) => runnerSource(
  config,
  body: _enqueueRunnerSourceText.replaceAll('{{name}}', _literal(name)).replaceAll('{{input}}', _literal(input)),
);

/// The text of [enqueueRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _enqueueRunnerSourceText = '''
Map<String, Object?> _run(App<Object?, Object?> app) {
  const name = {{name}};
  final job = [for (final job in app.jobRegistry.jobs) if (job.name == name) job].firstOrNull;
  if (job == null || job is ScheduledJob<Object?>) {
    final names = [for (final job in app.jobRegistry.jobs) if (job is! ScheduledJob<Object?>) job.name];
    return _refused('cadence.required', '/job', job == null
        ? 'The app has no job \$name. Its queued jobs are: \${names.isEmpty ? 'none' : names.join(', ')}.'
        : 'The job \$name runs at the slots of its schedule. It is not enqueued.');
  }
  final Object? data;
  try {
    data = jsonDecode({{input}});
  } on FormatException catch (error) {
    return _refused('cadence.malformed', '/json', 'The input is not JSON: \${error.message}');
  }
  final checked = job.incoming.parse(data).andThen((value) => job.incoming.encode(value, direction: Direction.effect));
  return switch (checked) {
    Pass(:final value) => {
      'issues': const <Object?>[],
      'job': {'name': job.name, 'queue': job.queue.name, 'input': value},
    },
    Fail(:final issues) => {'issues': const <Object?>[], 'refused': _issues(issues)},
  };
}

Map<String, Object?> _refused(String code, String pointer, String reason) => {
  'issues': const <Object?>[],
  'refused': [
    {'code': code, 'pointer': pointer, 'reason': reason},
  ],
};
''';

/// Gives a Dart string literal of [text].
String _literal(String text) => jsonEncode(text).replaceAll(r'$', r'\$');

/// Runs `cadence job enqueue <Job> --input <input> --env <name>`, and gives the exit code.
///
/// A runner builds the app with the tooling root and checks the input with the contract of the job, as an
/// `EnqueueJob` effect does. Then the command sends the job to the queue `<prefix>-<queue>` of the environment, with
/// a new job id, and writes the id to [out]. With a [suffix], the queue is `<prefix>-<queue>-<suffix>`. The command does not use the outbox: it changes no data of the app, so
/// there is no transaction to join.
///
/// The exit code is [exitOk] if the queue has the job. It is [exitProblem] if the contract or the queue refused the
/// job, and [exitConfig] if the app does not build. This method does not throw.
Future<int> enqueueJob(
  CadenceConfig config, {
  required String job,
  required String input,
  required String environment,
  required SqsClient client,
  required String prefix,
  String suffix = '',
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
  DateTime Function() now = DateTime.now,
  Random? random,
}) async {
  final (result, code) = await runRunner(
    config,
    'job',
    enqueueRunnerSource(config, job, input),
    directory: directory,
    runner: runner,
    err: err,
  );
  if (result == null) return code;
  if (buildFailed(err, result, 'the job was not enqueued') || _refused(err, job, result)) return exitProblem;
  final checked = result['job']! as Map<String, Object?>;
  final queue = sqsQueueName(prefix, '${checked['queue'] ?? ''}', suffix: suffix);
  final jobId = _jobId(random ?? Random.secure());
  final body = _messageOf(jobId, job, checked, at: now().toUtc());
  if (await _send(client, queue, body) case Fail(:final issues)) {
    return _notTaken(err, 'cadence job: the queue $queue of $environment did not take the job $job.', issues);
  }
  out.writeln('cadence job: the job $job is in the queue $queue with the id $jobId.');
  return exitOk;
}

/// Writes the [message] and the causes of the [issues] to [err], and gives [exitProblem].
int _notTaken(StringSink err, String message, Issues issues) {
  err.writeln(message);
  _writeCauses(err, issues);
  return exitProblem;
}

/// Gives whether the app refused the input of the [job] in the [result]. If it did, writes the issues to [err].
bool _refused(StringSink err, String job, Map<String, Object?> result) {
  if (result['refused'] case final List<Object?> refused) {
    err.writeln('cadence job: the job $job was not enqueued:');
    writeIssues(err, objectsOf(refused));
    return true;
  }
  return false;
}

/// Writes the code and the cause of each of the [issues] that has a cause from the queue.
void _writeCauses(StringSink err, Issues issues) {
  for (final issue in issues) {
    if (issue.kind case UpstreamFailed(:final cause?)) err.writeln('  - ${issue.code}: $cause');
  }
}

/// Gives a new id of a job from eight random bytes of [bits].
String _jobId(Random bits) =>
    'job_cli_${List.generate(8, (_) => bits.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';

/// Gives the body of the SQS message of the [job] with the [jobId]. The [checked] job comes from the runner, and [at] is the time of the enqueue.
Checked<String> _messageOf(String jobId, String job, Map<String, Object?> checked, {required DateTime at}) =>
    SqsJobMessage.encode(
      QueuedJob(
        jobId: JobId(jobId),
        name: job,
        input: checked['input'],
        enqueuedAt: at,
        dueAt: at,
        queue: '${checked['queue'] ?? ''}',
      ),
    );

/// Finds the URL of the [queue] with the [client], and sends the [body] to it. If there is no [body], sends nothing.
Future<Checked<String>> _send(SqsClient client, String queue, Checked<String> body) async => switch (body) {
  Fail(:final issues) => Fail(issues),
  Pass(value: final text) => switch (await client.queueUrl(queue)) {
    Pass(:final value) => await client.send(value, text),
    Fail(:final issues) => Fail<String>(issues),
  },
};

/// Gives the name of the SQS queue of the [queue] of the jobs, with the [prefix] and the [suffix] of the environment.
///
/// SQS accepts only letters, digits, `-` and `_` in the name of a queue. Thus each other character becomes `-`, as in
/// the CDK and Terraform templates: the queue `cadence.outbox` of `shop-prod` is `shop-prod-cadence-outbox`. With the
/// suffix `dev`, it is `shop-prod-cadence-outbox-dev`.
String sqsQueueName(String prefix, String queue, {String suffix = ''}) =>
    '$prefix-${queue.replaceAll(RegExp('[^A-Za-z0-9_-]'), '-')}${nameEndOf(suffix)}';

/// Gives the end of a resource name for the [suffix]: `-<suffix>`, or the empty text if there is no suffix.
String nameEndOf(String suffix) => suffix.isEmpty ? '' : '-$suffix';
