import 'dart:io';

import 'package:test/test.dart';

import '../tool/src/reference_rules.dart';

void main() {
  final rows = issueKindsIn(Directory('.'));
  IssueKindRow row(String code) => rows.singleWhere((row) => row.code == code);

  test('each kind comes from its source, with its status, params and default source', () {
    final notFound = row('cadence.not_found');
    expect((notFound.name, notFound.package, notFound.status), ('NotFound', 'cadence_contract', 404));
    expect(notFound.params, ['resource', 'id?']);
    expect(row('cadence.malformed').source, 'body');
  });

  test('a kind gets its visibility and its source from the class that it extends', () {
    expect(row('cadence.unexpected').internal, isTrue);
    expect(row('cadence.unexpected').source, 'internal');
    expect(row('cadence.required').source, 'body');
    expect(row('cadence.not_found').internal, isFalse);
  });

  test('a field with params gives the params of its class', () {
    expect(row('cadence.too_large').params, ['measure', 'limit', 'inclusive']);
  });

  test('each node comes from the enum, in its order, with its phase and wire name', () {
    final nodes = nodesIn(Directory('.'));
    expect(nodes.first, (
      name: 'isServiceAvailable',
      phase: 'system',
      wireName: 'is_service_available',
      summary: 'Is the service available? If not, 503.',
    ));
    expect(nodes.map((node) => node.wireName), containsAll(['handle', 'settle', 'safety_net']));
    expect([
      for (final node in nodes)
        if (!nodeHooks.containsKey(node.wireName)) node.wireName,
    ], isEmpty);
  });

  test('each command comes from the usage text, with its forms and options', () {
    final commands = commandsIn(Directory('.'));
    final check = commands.singleWhere((command) => command.forms.first == 'check');
    expect(check.description, startsWith('Build the app with the tooling root'));
    expect([for (final (name, _) in check.options) name], ['--suggest-issues', '--issues', '--fail']);
    final job = commands.singleWhere((command) => command.forms.first.startsWith('job '));
    expect(job.forms, hasLength(3));
    expect(job.options, isEmpty);
  });

  test('each generated page is equal to the code', () {
    expect(referenceProblems(Directory('.')), isEmpty);
  });
}
