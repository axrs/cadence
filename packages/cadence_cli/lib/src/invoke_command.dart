/// The command `cadence invoke`.
library;

import 'dart:convert';
import 'dart:io';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
import 'runner_result.dart';

/// Gives the source of the runner of `cadence invoke` for the [config] and the event in the file [eventPath].
///
/// The runner builds the app as [runnerSource] tells. Then it gives the event to `cadence_lambda`, as the Lambda
/// runtime does:
///
/// - An SQS batch or an EventBridge Scheduler event goes to `answerJobs`, with a `JobRunner` of the app.
/// - Each other event goes to `LambdaRuntime.answer`, with `EventFormats.auto()`. The runner also runs the work after
///   the response. The package of the service must have `cadence_lambda` as a dependency or as a dev dependency.
///
/// The result has `issues`, which are the issues of the build. It also has `reply`, the payload of the answer, or
/// `refused`, the issues of an event that the adapter cannot answer.
String invokeRunnerSource(CadenceConfig config, String eventPath) => runnerSource(
  config,
  imports: const ['package:cadence_lambda/cadence_lambda.dart as lambda'],
  body: _invokeRunnerSourceText.replaceAll('{{eventPath}}', _literal(eventPath)),
);

/// The text of [invokeRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _invokeRunnerSourceText = '''
Future<Map<String, Object?>> _run(App<Object?, Object?> app) async {
  final event = jsonDecode(File({{eventPath}}).readAsStringSync());
  final invocation = lambda.Invocation(
    requestId: 'cadence-invoke',
    deadline: DateTime.now().toUtc().add(const Duration(minutes: 15)),
    functionArn: 'arn:aws:lambda:local:000000000000:function:cadence-invoke',
    payload: event,
  );
  final jobs = event is Map<String, Object?> && (lambda.SchedulerEvent.recognises(event) || lambda.isSqsBatch(event));
  if (jobs && app.jobRegistry.jobs.isEmpty) {
    return {
      'issues': const <Object?>[],
      'refused': [
        {'code': 'cadence.required', 'pointer': '/settings/jobs', 'reason': 'The event is for jobs, and the app has no jobs.'},
      ],
    };
  }
  final answered = jobs
      ? await lambda.answerJobs(JobRunner.of(app), invocation)
      : await lambda.LambdaRuntime.answer(app, lambda.EventFormats.auto(), invocation);
  switch (answered) {
    case Fail(:final issues):
      return {'issues': const <Object?>[], 'refused': _issues(issues)};
    case Pass(:final value):
      await value.afterResponse?.call();
      final reply = switch (value) {
        lambda.BufferedReply(:final payload) => payload,
        lambda.StreamedReply() => null,
      };
      return {'issues': const <Object?>[], 'reply': reply};
  }
}
''';

/// Gives a Dart string literal of [text].
String _literal(String text) => jsonEncode(text).replaceAll(r'$', r'\$');

/// Runs `cadence invoke <event>` for the [config] of the service in [directory], and gives the exit code.
///
/// The command reads the event of the file [event]. These events are possible:
///
/// - an API Gateway v1 or v2 event;
/// - a Function URL event;
/// - an ALB event;
/// - an SQS batch of jobs;
/// - an EventBridge Scheduler event of a job.
///
/// The jobs run with the job store of the tooling root. It builds the app with the tooling root, and each caller is
/// anonymous. Then it gives the event to the Lambda adapter, and writes the payload of the answer to [out] as JSON.
/// This payload is the payload that the function gives to Lambda.
///
/// The exit code is:
///
/// - [exitOk] if the adapter answered the event. An HTTP failure, for example `404`, is also an answer.
/// - [exitProblem] if the file is not a JSON object, the build has issues, the runner gives no result, or the adapter
///   refused the event.
/// - [exitConfig] if a function of the configuration does not agree with its contract.
///
/// This method does not throw.
Future<int> invoke(
  CadenceConfig config,
  String event, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
}) async {
  final file = File(event).absolute;
  if (!await _isObject(file, event, err)) return exitProblem;
  final (result, code) = await runRunner(
    config,
    'invoke',
    invokeRunnerSource(config, file.path),
    directory: directory,
    runner: runner,
    err: err,
  );
  if (result == null) return code;
  if (buildFailed(err, result, 'the event was not invoked')) return exitProblem;
  if (result['refused'] case final List<Object?> refused) {
    err.writeln('The Lambda adapter refused the event:');
    writeIssues(err, objectsOf(refused));
    return exitProblem;
  }
  out.writeln(const JsonEncoder.withIndent('  ').convert(result['reply']));
  return exitOk;
}

/// Gives whether the [file] of the [event] holds a JSON object. If not, writes why to [err].
Future<bool> _isObject(File file, String event, StringSink err) async {
  try {
    if (jsonDecode(await file.readAsString()) is Map<String, Object?>) return true;
    err.writeln('The event in $event is not a JSON object.');
  } on Object catch (error) {
    err.writeln('The event in $event cannot be read as JSON: $error');
  }
  return false;
}
