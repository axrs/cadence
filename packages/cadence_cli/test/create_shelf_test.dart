@Tags(['e2e'])
library;

import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:test/test.dart';

import 'support/delete_folder.dart';
import 'support/new_project.dart';
import 'support/test_pub_cache.dart';

/// Runs `cadence add job` and `cadence add webhook stripe` in [service], and gives what they print.
Future<StringBuffer> _addJobAndWebhook(Directory service) async {
  final out = StringBuffer();
  final err = StringBuffer();
  expect(
    await runCli(['add', 'job', 'SendReminder'], directory: service, out: out, err: err),
    exitOk,
    reason: '$err',
  );
  expect(
    await runCli(['add', 'webhook', 'stripe'], directory: service, out: out, err: err),
    exitOk,
    reason: '$err',
  );
  return out;
}

/// Writes a test in [service] that builds an app with the lines of App.build in [printed].
///
/// Each line that the command prints for App.build is Dart, with the type of the dependencies of the project.
void _writePrintedLinesTest(Directory service, String printed) {
  final lines = printed.split('\n').map((line) => line.trim());
  final jobs = lines.firstWhere((line) => line.startsWith('jobs: Jobs(registry: JobRegistry([sendReminderJob'));
  final effects = lines.firstWhere((line) => line.startsWith('effects: EffectHandling('));
  String store(String line) =>
      line.replaceAll('<the job store>', 'FakeJobStore()').replaceAll('<the outbox store>', 'FakeOutboxStore()');
  File('${service.path}/test/jobs/printed_lines_test.dart').writeAsStringSync('''
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:my_notes_service/jobs/send_reminder_job.dart';
import 'package:my_notes_service/my_notes_deps.dart';
import 'package:test/test.dart';

void main() {
  test('the lines of cadence add build an app', () {
    final app = App.build<MyNotesDeps, MyNotesDeps>(
      routes: const [],
      root: MyNotesDeps.fake(),
      work: FakeUnitOfWork<MyNotesDeps>(),
      ${store(effects)}
      ${store(jobs)}
    );
    expect(app, isA<Pass<App<MyNotesDeps, MyNotesDeps>>>());
  });
}
''');
}

/// Runs each step of [steps] in [service], one after the other, and expects that each step gives 0.
Future<void> _expectSteps(Directory service, List<List<String>> steps) async {
  for (final arguments in steps) {
    final result = await projectStep(service.path, arguments);
    expect(result.valueOrNull?.$1, 0, reason: 'dart ${arguments.join(' ')}:\n${result.valueOrNull?.$2 ?? ''}');
  }
}

/// The tests of a new shelf project. They use one project, which `setUpAll` makes, because each project takes time.
///
/// The tests run in their order. The second test adds files to the project of the first test.
void main() {
  late Directory directory;
  late Directory service;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('cadence_create_');
    service = await newProject(directory);
  });

  tearDownAll(() => deleteFolder(directory));

  test(newProjectTest('shelf'), () => expectProjectPasses(service), timeout: kProjectTimeout);

  test(
    'a job and a Stripe webhook in a new shelf project have no analysis issue, and their tests pass',
    () async {
      final out = await _addJobAndWebhook(service);
      _writePrintedLinesTest(service, '$out');
      await _expectSteps(service, [
        ['pub', 'add', 'cadence_webhooks', '--offline'],
        ['format', '.'],
        ['analyze', '--fatal-infos'],
        ['test', 'test/jobs', 'test/webhooks'],
      ]);
    },
    timeout: kProjectTimeout,
  );
}
