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
    expect([for (final (name, _) in check.options) name], ['--suggest-issues', '--issues', '--fail', '--samples']);
    final list = commands.singleWhere((command) => command.forms.first == 'job list');
    expect(list.description, startsWith('List the jobs'));
    expect([for (final (name, _) in list.options) name], ['--json']);
    final job = commands.singleWhere((command) => command.forms.first.startsWith('job enqueue'));
    expect(job.forms, hasLength(3));
    expect(job.options, isEmpty);
    final messages = commands.singleWhere((command) => command.forms.first == 'messages check');
    expect(messages.options, contains(('--base <locale>', 'The base locale. The default is en.')));
  });

  test('each option of the usage has its text', () {
    expect(usageProblems(commandsIn(Directory('.'))), isEmpty);
  });

  test('an option with no text is a problem', () {
    final rows = <CommandRow>[
      (forms: ['routes'], description: 'List the routes.', options: [('--uses <name> List each endpoint.', '')]),
    ];
    expect(usageProblems(rows), [contains('`--uses <name> List each endpoint.` of `cadence routes` has no text')]);
  });

  test('each policy gives its settings and defaults from its constructor', () {
    final policies = policiesIn(Directory('.'));
    final limits = {for (final setting in policies['RequestLimits']!) setting.name: setting.defaultValue};
    expect(limits['timeouts'], '.standard');
    final trace = {for (final setting in policies['TracePolicy']!) setting.name: setting.defaultValue};
    expect(trace, {'store': null, 'keep': 'TraceSampling.standard()'});
  });

  test('each standard metric has its name and its dimensions', () {
    final duration = metricsIn(Directory('.')).firstWhere((row) => row.field == 'duration');
    expect(duration.name, 'http.server.request.duration');
    expect(duration.dimensions, ['method', 'route', 'status', 'version']);
  });

  test('each header that the code uses has a note, and each note is in the code', () {
    expect(headersIn(Directory('.')).difference(headerNotes.keys.toSet()), isEmpty);
    expect(headersIn(Directory('.')), containsAll(['accept', 'etag', 'authorization']));
  });

  test('each lint rule has its severity, its message, its fix and its quick fix', () {
    final lints = {for (final row in lintsIn(Directory('.'))) row.name: row};
    expect(lints['rules_must_be_const']!.severity, 'error');
    expect(lints['prefer_generated_contracts']!.severity, 'info');
    expect(lints['prefer_generated_contracts']!.quickFix, 'ConvertToAnnotations');
    expect(lints['avoid_throw_in_handler']!.fix, startsWith('Give the failure as a value'));
  });

  test('each package has its description and its cadence dependencies', () {
    final packages = {for (final row in packagesIn(Directory('.'))) row.name: row};
    expect(packages['cadence_contract']!.uses, isEmpty);
    expect(packages['cadence']!.uses, ['cadence_contract']);
    expect(packages['cadence_shelf']!.description, isNotEmpty);
  });

  test('each generated page is equal to the code', () {
    expect(referenceProblems(Directory('.')), isEmpty);
  });
}
