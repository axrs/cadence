@Tags(['e2e'])
library;

import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:test/test.dart';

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

  tearDownAll(() => directory.delete(recursive: true));

  test(newProjectTest('shelf'), () => expectProjectPasses(service), timeout: kProjectTimeout);

  test('a job and a Stripe webhook in a new shelf project have no analysis issue, and their tests pass', () async {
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
    for (final arguments in [
      ['pub', 'add', 'cadence_webhooks', '--offline'],
      ['format', '.'],
      ['analyze', '--fatal-infos'],
      ['test', 'test/jobs', 'test/webhooks'],
    ]) {
      final result = await projectStep(arguments, service.path);
      expect(result.valueOrNull?.$1, 0, reason: 'dart ${arguments.join(' ')}:\n${result.valueOrNull?.$2 ?? ''}');
    }
  }, timeout: kProjectTimeout);
}
