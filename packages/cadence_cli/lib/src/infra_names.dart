part of 'infra_command.dart';

/// Gives the names of the [export] that the template of the [format] cannot use in AWS, one problem for each.
///
/// - The name of a queue becomes the name of an SQS queue and of a variable. Two queues must not give the same name.
/// - The Terraform module uses the name of a function for the Lambda function, and the name of a job for its schedule.
///   The construct of CDK does not use these two names.
List<String> _nameProblems(Map<String, Object?> export, InfraFormat format) => [
  ..._queueProblems([for (final queue in objectsOf(export['queues'])) '${queue['name']}']),
  if (format == .terraform) ...[
    ..._functionProblems(export),
    for (final schedule in objectsOf(export['schedules']))
      if (!_scheduleName.hasMatch('${schedule['job']}'))
        'the job ${schedule['job']} has a schedule. Use only letters, digits, ".", "_" and "-" in its name',
  ],
];

/// The pattern of the name of a schedule of EventBridge Scheduler.
final _scheduleName = RegExp(r'^[A-Za-z0-9._-]+$');

/// The characters that the templates replace in the name of a queue.
final _notInVariable = RegExp('[^A-Za-z0-9]');

/// Gives a problem if the [export] has a function `jobs` and also needs the function that runs the jobs.
List<String> _functionProblems(Map<String, Object?> export) => [
  if (objectsOf(export['queues']).isNotEmpty || objectsOf(export['schedules']).isNotEmpty)
    for (final function in objectsOf(export['functions']))
      if (function['name'] == 'jobs')
        'the function jobs has the name of the function that runs the jobs. Give it a different name',
];

/// Gives a problem for each two queues of the [names] that get one name or one variable in AWS.
///
/// The name of the dead-letter queue of `mail` is `mail-dead`, so a queue `mail-dead` also has a problem.
List<String> _queueProblems(List<String> names) {
  final owners = <String, String>{};
  final problems = <String>[];
  for (final name in names) {
    final key = name.toUpperCase().replaceAll(_notInVariable, '_');
    for (final taken in [key, '${key}_DEAD']) {
      final other = owners[taken];
      if (other != null) problems.add('the queues $other and $name get the same name in AWS. Rename one of them');
      owners[taken] = name;
    }
  }
  return problems;
}

/// Gives whether the template of the [format] can deploy the [export]. If not, writes each problem to [err].
bool _deployable(Map<String, Object?> export, InfraFormat format, StringSink err) {
  final expressed = _expressed(export, err);
  final problems = _nameProblems(export, format);
  if (problems.isEmpty) return expressed;
  err.writeln('AWS does not accept these names:');
  for (final problem in problems) {
    err.writeln('  - $problem');
  }
  return false;
}
