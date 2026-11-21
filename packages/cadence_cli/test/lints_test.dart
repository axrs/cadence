import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// The time limit of a test that analyzes a project with the plugin. On a busy machine, for example when `task check`
/// runs the tests of each package at the same time, the analysis takes more than the default 30 seconds.
const _kAnalysis = Timeout(Duration(minutes: 5));

void main() {
  test(
    'runLints runs each rule of cadence_lints, and gives each finding with its place',
    tags: 'e2e',
    timeout: _kAnalysis,
    () async {
      final findings = (await runLints(['test/fixtures/lints'])).valueOrNull!;
      expect(
        [for (final finding in findings) (p.basename(finding.path), finding.line, finding.rule)],
        [('app.dart', 24, 'avoid_throw_in_handler'), ('app.dart', 10, 'unsafe_methods_declare_idempotency')],
      );
      expect('${findings.first}', endsWith('app.dart:24:27 avoid_throw_in_handler: ${findings.first.message}'));
      expect(lintRules, hasLength(5));
    },
  );

  test('a folder that does not exist has no findings', () async {
    expect(await runLints(['test/fixtures/none']), isA<Pass<List<LintFinding>>>());
    expect((await runLints(['test/fixtures/none'])).valueOrNull, isEmpty);
  });

  test(
    'the code of the example shop is its lib folder and the lib folder of its contracts',
    tags: 'e2e',
    timeout: _kAnalysis,
    () async {
      final folders = lintFolders(Directory('../../examples/shop/shop_service'));
      expect(folders.map((folder) => p.split(p.normalize(folder)).reversed.take(2).toList().reversed.join('/')), [
        'shop_service/lib',
        'shop_contracts/lib',
      ]);
      expect((await runLints(folders)).valueOrNull, isEmpty);
    },
  );

  test('a service with no pubspec gives only its lib folder', () {
    expect(lintFolders(Directory('test/fixtures/none')), [p.join(p.absolute('test/fixtures/none'), 'lib')]);
  });
}
