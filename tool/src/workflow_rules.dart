/// The rule that a GitHub workflow only calls `task`, and a checker for it.
library;

import 'dart:io';

import 'package:yaml/yaml.dart';

/// The options of `task` that take a value. The next word is the value, not the name of a task.
const kTaskOptionsWithValue = {
  '-C',
  '--concurrency',
  '-o',
  '--output',
  '--output-group-begin',
  '--output-group-end',
};

/// The options of `task` that take no value. Each other option, for example `--taskfile` or `--dir`, is refused.
const kTaskFlags = {'-p', '--parallel', '-v', '--verbose', '-s', '--silent', '-f', '--force', '--color'};

/// The tasks that run only on a local machine, when a person asks for them. A workflow must not call them.
///
/// `lint` runs DCM, which needs a license. CI has no license, so CI never runs DCM.
/// `clones` runs clonescope. It has no exit code for a gate and no baseline, so CI never runs it.
const kLocalOnlyTasks = {'lint', 'clones'};

/// Gives the names of the tasks of the [taskfile] text that a person can call: the tasks that are not internal.
Set<String> publicTasks(String taskfile) {
  final tasks = switch (loadYaml(taskfile)) {
    YamlMap(:final nodes) => nodes['tasks'],
    _ => null,
  };
  if (tasks is! YamlMap) return const {};
  return {
    for (final MapEntry(:key, :value) in tasks.entries)
      if (!(value is YamlMap && value['internal'] == true)) '$key',
  };
}

/// Gives the problems of the `run:` lines of the GitHub workflow [yaml], with the [tasks] of the Taskfile.
///
/// A `run:` line must be one call of `task`, with options of `task` and the names of tasks that exist. It must not
/// call a task of [kLocalOnlyTasks]. The [file] is the name of the workflow in each problem.
///
/// The workflow must also agree with these rules:
///
/// - It has a top-level `permissions:`, so the token of the workflow does not get the default rights. The workflow and
///   its jobs give the token no right to write.
/// - It has no `pull_request_target` trigger, which gives the secrets to a workflow of a pull request.
/// - Each `uses:` of an action gives a full commit SHA, because a tag can move to other code.
/// - Each `actions/checkout` has `persist-credentials: false`, and no `ref` of the event.
/// - A `run:` line has no `${{ }}`. GitHub puts the text in the line before the shell reads the quotes.
List<String> checkWorkflow(String file, String yaml, Set<String> tasks) {
  final problems = <String>[];
  final document = loadYaml(yaml);
  final jobs = switch (document) {
    YamlMap(:final nodes) => nodes['jobs'],
    _ => null,
  };
  if (jobs is! YamlMap) return ['$file: the workflow has no jobs.'];
  if (_field(document, 'permissions') == null) {
    problems.add('$file: the workflow has no top-level permissions. Add "permissions: contents: read".');
  }
  if (_triggers(_field(document, 'on')?.value).contains('pull_request_target')) {
    problems.add('$file: the trigger pull_request_target gives the secrets to a pull request. Use pull_request.');
  }
  if (_writes(_field(document, 'permissions'))) problems.add('$file: $_writeProblem');
  for (final MapEntry(key: job, value: body) in jobs.entries) {
    if (_writes(_field(body, 'permissions'))) problems.add('$file: the job $job: $_writeProblem');
    final steps = _field(body, 'steps');
    if (steps is! YamlList) continue;
    for (final (index, step) in steps.indexed) {
      final where = '$file: the step ${index + 1} of the job $job';
      if (_field(step, 'uses')?.value case final Object uses when !_pinned('$uses')) {
        problems.add('$where: the action $uses is not pinned by a full commit SHA.');
      }
      problems.addAll(_checkCheckout(step).map((problem) => '$where: $problem'));
      final run = _field(step, 'run')?.value;
      if (run == null) continue;
      final problem = _checkRun('$run', tasks);
      if (problem != null) problems.add('$where: $problem');
    }
  }
  return problems;
}

/// Gives the problems of each GitHub workflow in `.github/workflows` of [root], with the tasks of `Taskfile.yml`.
List<String> checkWorkflows(Directory root) {
  final taskfile = File('${root.path}/Taskfile.yml');
  if (!taskfile.existsSync()) return ['Taskfile.yml does not exist.'];
  final tasks = publicTasks(taskfile.readAsStringSync());
  final folder = Directory('${root.path}/.github/workflows');
  if (!folder.existsSync()) return const [];
  final files = folder.listSync().whereType<File>().where((f) => f.path.endsWith('.yaml') || f.path.endsWith('.yml'));
  return [
    for (final file in files)
      ...checkWorkflow(
        '.github/workflows/${file.uri.pathSegments.lastOrNull ?? file.path}',
        file.readAsStringSync(),
        tasks,
      ),
  ];
}

/// Whether the action [uses] is pinned: `owner/repo@<40 hexadecimal digits>`, or an action in the repository.
bool _pinned(String uses) => uses.startsWith('./') || RegExp(r'^[\w.-]+/[\w./-]+@[0-9a-f]{40}$').hasMatch(uses);

const _writeProblem = 'the permissions give the token the right to write. Give only read.';

/// Gives the names of the triggers of the value of `on:`, which is a name, a list of names or a map.
Set<String> _triggers(Object? on) => switch (on) {
  final String name => {name},
  YamlMap(:final keys) => {for (final key in keys) '$key'},
  final YamlList names => {for (final name in names) '$name'},
  _ => const {},
};

/// Whether the [permissions] give the token a right to write.
bool _writes(YamlNode? permissions) => switch (permissions?.value) {
  final String all => all != 'read-all',
  final YamlMap rights => rights.values.contains('write'),
  _ => false,
};

/// Gives the problems of a [step] that uses `actions/checkout`.
List<String> _checkCheckout(Object? step) {
  if (!'${_field(step, 'uses')?.value}'.startsWith('actions/checkout@')) return const [];
  final options = _field(step, 'with');
  return [
    if (_field(options, 'persist-credentials')?.value != false)
      'the checkout keeps the token. Add "persist-credentials: false".',
    if ('${_field(options, 'ref')?.value}'.contains(r'${{'))
      r'the checkout has a ref with ${{ }}, which can be the code of another person.',
  ];
}

/// Gives the node of the [key] of the [map], or `null` if [map] is not a YAML map or has no [key].
YamlNode? _field(Object? map, String key) => map is YamlMap ? map.nodes[key] : null;

String? _checkRun(String run, Set<String> tasks) {
  if (run.contains(r'${{')) {
    return r'the run line has ${{ }}. GitHub puts its text in the line before the shell reads the quotes.';
  }
  if (run.trim().contains('\n')) {
    return 'the run line has more than one line. Call one task, and put the commands in it.';
  }
  if (_shellCharacter(run.trim()) case final char?) {
    return 'the run line has the shell character `$char`. Call only task, with its options and the names of tasks.';
  }
  final words = _words(run.trim());
  if (words.firstOrNull != 'task') {
    return 'the run line must only call task. Put the commands in a task of Taskfile.yml.';
  }
  final called = <String>[];
  for (var index = 1; index < words.length; index++) {
    final word = words[index];
    // `split` always gives one item or more, so the list is not empty.
    // ignore: avoid-unsafe-collection-methods
    final option = word.split('=').first;
    if (kTaskOptionsWithValue.contains(word)) {
      index++;
    } else if (word.contains('=') && kTaskOptionsWithValue.contains(option)) {
      continue;
    } else if (kTaskFlags.contains(word)) {
      continue;
    } else if (word.startsWith('-')) {
      return 'the run line has the option $option of task, which a workflow must not use.';
    } else if (word.contains('=')) {
      return 'the run line sets the variable $option. Put the value in Taskfile.yml.';
    } else {
      called.add(word);
    }
  }
  if (called.isEmpty) return 'the run line calls no task.';
  final local = called.where(kLocalOnlyTasks.contains).toList();
  if (local.isNotEmpty) {
    return 'the task ${local.join(', ')} runs only on a local machine, when a person asks for it.';
  }
  final missing = [
    for (final name in called)
      if (!tasks.contains(name)) name,
  ];
  if (missing.isNotEmpty) return 'Taskfile.yml has no task ${missing.join(', ')} that a person can call.';
  return null;
}

/// Gives the first character of [line] that a shell reads as a command, or `null` if there is none.
///
/// In single quotes, a shell reads each character as text. In double quotes, `$`, a backtick and `\` still operate.
String? _shellCharacter(String line) {
  String? quote;
  for (final char in line.split('')) {
    if (quote == "'") {
      if (char == "'") quote = null;
    } else if (quote == '"') {
      if (char == '"') {
        quote = null;
      } else if (r'$`\'.contains(char)) {
        return char;
      }
    } else if (char == "'" || char == '"') {
      quote = char;
    } else if (r';|&$`(){}<>\'.contains(char) || char == '\t') {
      return char == '\t' ? 'tab' : char;
    }
  }
  return null;
}

/// Splits the [line] into words, as a shell does. A word in single or double quotes keeps its spaces.
List<String> _words(String line) {
  final words = <String>[];
  final word = StringBuffer();
  String? quote;
  var started = false;
  for (final char in line.split('')) {
    if (quote != null) {
      if (char == quote) {
        quote = null;
      } else {
        word.write(char);
      }
    } else if (char == "'" || char == '"') {
      quote = char;
      started = true;
    } else if (char == ' ') {
      if (started) words.add(word.toString());
      word.clear();
      started = false;
    } else {
      word.write(char);
      started = true;
    }
  }
  if (started) words.add(word.toString());
  return words;
}
