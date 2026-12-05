part of 'app_runner.dart';

/// Gives the source of the runner of `cadence check` for the [config].
///
/// The runner builds the app as [runnerSource] tells. Then it compares the contract snapshot of each version with its
/// file in `test/contracts`. The package of the service must have `cadence_test` as a dependency or as a dev
/// dependency.
///
/// The result has `issues`, `namespace`, `warnings`, `snapshots` and `documented`. The `namespace` is the namespace
/// of `App.build`, and each snapshot has the codes in it. For each version, a snapshot has `version`,
/// `file`, `state` (`current`, `missing` or `changed`), and the `breaking` and `nonBreaking` changes. The
/// `documented` map has the codes of the `documentedIssues` of each endpoint, by the name of the endpoint. The
/// `declared` map has the domain kinds of `issues` less the implied kinds, with the class name of each kind by its
/// code. The `untested` map has the reason of each kind in `untested`, by its code.
///
/// If [samples] is `true`, the result has `samples`. For each endpoint, it has the problems of its sample request.
/// For each contract of a response, it has the problems of `rulesAgreeProblems`.
String checkRunnerSource(CadenceConfig config, {bool samples = false}) => runnerSource(
  config,
  imports: const ['package:cadence_test/cadence_test.dart'],
  body: 'const _withSamples = $samples;\n\n$_checkRunnerSourceText',
);

/// The text of [checkRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _checkRunnerSourceText = r'''
Map<String, Object?> _run(App<Object?, Object?> app) => {
  'issues': const <Object?>[],
  'namespace': app.namespace,
  'warnings': _issues(app.warnings),
  'snapshots': [for (final version in app.versions.known) _snapshot(app, version)],
  'documented': {
    for (final route in app.routes)
      route.endpoint.name: [
        for (final infos in route.endpoint.documentedIssues.values)
          for (final info in infos) info.code,
      ],
  },
  'declared': {
    for (final route in app.routes)
      route.endpoint.name: {
        for (final info in route.endpoint.issues.difference(route.endpoint.impliedIssues))
          info.code: _kindName(info),
      },
  },
  'untested': {
    for (final route in app.routes)
      route.endpoint.name: {
        for (final MapEntry(:key, :value) in route.endpoint.untested.entries) key.code: value,
      },
  },
  if (_withSamples) 'samples': _samples(app),
};

List<Object?> _samples(App<Object?, Object?> app) {
  final seen = <String>{};
  return [
    for (final route in app.routes) ...[
      {
        'name': 'the request of ${route.endpoint.name}',
        'problems': switch (sampleRequest(route.endpoint)) {
          Fail(:final issues) => [
            for (final issue in issues) 'no sample at "${issue.at.pointer}": ${issue.kind.params['reason'] ?? issue.code}',
          ],
          Pass() => const <String>[],
        },
      },
      for (final spec in route.endpoint.responses.values)
        for (final contract in [?spec.contract, for (final (_, contract) in spec.versions) contract])
          if (seen.add(contract.name)) {'name': contract.name, 'problems': _agree(contract)},
    ],
  ];
}

List<String> _agree(Contract<Object?> contract) {
  try {
    return rulesAgreeProblems(contract);
  } on Object catch (error) {
    return ['the check stopped: $error'];
  }
}

String _kindName(IssueInfo<IssueKind> info) {
  final type = '${info.runtimeType}';
  final start = type.indexOf('<');
  return start < 0 ? type : type.substring(start + 1, type.length - 1);
}

Map<String, Object?> _snapshot(App<Object?, Object?> app, ApiVersion version) {
  final path = 'test/contracts/v$version.snapshot.json';
  final found = {'version': '$version', 'file': path};
  final file = File(path);
  if (!file.existsSync()) return {...found, 'state': 'missing'};
  final text = contractSnapshot(app.routes, version: version, effects: app.effectRegistry, namespace: app.namespace);
  final kept = file.readAsStringSync().replaceAll('\r\n', '\n');
  if (kept == text) return {...found, 'state': 'current'};
  final diff = ContractDiff.of(jsonDecode(kept), jsonDecode(text));
  return {
    ...found,
    'state': 'changed',
    'breaking': [for (final change in diff.breaking) '$change'],
    'nonBreaking': [for (final change in diff.nonBreaking) '$change'],
  };
}
''';
