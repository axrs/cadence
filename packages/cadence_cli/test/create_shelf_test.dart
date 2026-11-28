@Tags(['e2e'])
library;

import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:test/test.dart';

import 'support/delete_folder.dart';
import 'support/new_project.dart';
import 'support/test_pub_cache.dart';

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
      // Each line that the command prints for App.build is Dart, with the type of the dependencies of the project.
      final printed = '$out'.split('\n').map((line) => line.trim());
      final jobs = printed.firstWhere((line) => line.startsWith('jobs: Jobs(registry: JobRegistry([sendReminderJob'));
      final effects = printed.firstWhere((line) => line.startsWith('effects: EffectHandling('));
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
      for (final arguments in [
        ['pub', 'add', 'cadence_webhooks', '--offline'],
        ['format', '.'],
        ['analyze', '--fatal-infos'],
        ['test', 'test/jobs', 'test/webhooks'],
      ]) {
        final result = await projectStep(service.path, arguments);
        expect(result.valueOrNull?.$1, 0, reason: 'dart ${arguments.join(' ')}:\n${result.valueOrNull?.$2 ?? ''}');
      }
    },
    timeout: kProjectTimeout,
  );
}
