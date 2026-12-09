import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/upgrade_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

String _lock(Map<String, String> versions) => [
  'packages:',
  for (final MapEntry(:key, :value) in versions.entries) ...[
    '  $key:',
    '    dependency: "direct main"',
    '    source: hosted',
    '    version: "$value"',
  ],
  'sdks:',
  '  dart: ">=3.11.0 <4.0.0"',
  '',
].join('\n');

const _rename = RenameIdentifier(
  name: 'rename_reply_reject',
  package: 'cadence',
  version: '0.2.0',
  from: 'Reply.reject',
  to: 'Reply.refuse',
);

void main() {
  group('compareVersions', () {
    test('compares the numbers, and puts a pre-release before its release', () {
      final sorted = ['0.2.0', '0.1.10', '0.1.10-dev.2', '0.1.9', '1.0.0', '0.1.10-dev.10', '0.1.10+build'];
      sorted.sort(compareVersions);
      expect(sorted, ['0.1.9', '0.1.10-dev.2', '0.1.10-dev.10', '0.1.10', '0.1.10+build', '0.2.0', '1.0.0']);
      expect(compareVersions('0.1.10', '0.1.10+build'), 0);
    });
  });

  group('codemodsFor', () {
    for (final (before, after, names) in [
      ('0.1.9', '0.2.0', ['rename_reply_reject']),
      ('0.1.9', '0.3.1', ['rename_reply_reject']),
      ('0.2.0', '0.3.0', <String>[]),
      ('0.1.8', '0.1.9', <String>[]),
    ]) {
      test('an upgrade from $before to $after gives the codemods $names', () {
        final codemods = codemodsFor([_rename], {'cadence': before}, {'cadence': after});
        expect(codemods.map((codemod) => codemod.name), names);
      });
    }

    test('an upgrade of another package gives no codemod of cadence', () {
      expect(codemodsFor([_rename], {'cadence_shelf': '0.1.0'}, {'cadence_shelf': '0.3.0'}), isEmpty);
    });

    test('the cadence packages have no codemods yet', () {
      expect(codemods, isEmpty);
    });
  });

  test('RenameIdentifier changes only the full identifier', () {
    expect(
      _rename.apply('Reply.reject(x); MyReply.reject(y); Reply.rejectAll(z);'),
      'Reply.refuse(x); MyReply.reject(y); Reply.rejectAll(z);',
    );
    expect(_rename.apply('Reply.ok()'), isNull);
  });

  group('upgrade', () {
    late Directory dir;
    late StringBuffer out;
    late StringBuffer err;
    late List<List<String>> steps;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cadence_upgrade_');
      await File(
        '${dir.path}/pubspec.lock',
      ).writeAsString(_lock({'cadence': '0.1.9', 'cadence_shelf': '0.1.4', 'path': '1.9.0'}));
      await Directory('${dir.path}/lib').create();
      await File('${dir.path}/lib/a.dart').writeAsString('final reply = Reply.reject(issues);\n');
      await Directory('${dir.path}/test').create();
      await File('${dir.path}/test/b.dart').writeAsString('// Reply.reject is in this comment.\n');
      await File('${dir.path}/test/c.dart').writeAsString('void main() {}\n');
      out = StringBuffer();
      err = StringBuffer();
      steps = [];
    });
    tearDown(() => dir.delete(recursive: true));

    Future<int> run({int code = 0, Map<String, String>? upgradeTo}) => upgrade(
      parseCadenceConfig(shop).valueOrNull!,
      directory: dir,
      runner: FakeAppRunner(const Pass({'issues': <Object?>[], 'snapshots': <Object?>[]})),
      out: out,
      err: err,
      offline: true,
      codemods: const [_rename],
      lints: (_) async => const Pass([]),
      step: (directory, arguments) async {
        steps.add([...arguments, directory]);
        if (upgradeTo != null) await File('$directory/pubspec.lock').writeAsString(_lock(upgradeTo));
        return Pass((code, 'pub output'));
      },
    );

    test('upgrades the cadence packages, runs the codemods of the new versions, and runs cadence check', () async {
      expect(await run(upgradeTo: {'cadence': '0.2.1', 'cadence_shelf': '0.1.4', 'path': '1.9.0'}), exitOk);
      expect(steps.single, ['pub', 'upgrade', '--offline', 'cadence', 'cadence_shelf', dir.path]);
      expect(File('${dir.path}/lib/a.dart').readAsStringSync(), 'final reply = Reply.refuse(issues);\n');
      expect(File('${dir.path}/test/b.dart').readAsStringSync(), '// Reply.refuse is in this comment.\n');
      final sep = Platform.pathSeparator;
      expect(out.toString().split('\n'), [
        'Upgraded 1 package(s):',
        '  cadence 0.1.9 -> 0.2.1',
        'Codemods changed 2 file(s):',
        '  lib${sep}a.dart: rename_reply_reject',
        '  test${sep}b.dart: rename_reply_reject',
        'App.build: the app builds.',
        'cadence_lints: no findings.',
        'cadence check: no issues.',
        '',
      ]);
    });

    test('if no version changes, runs no codemod', () async {
      expect(await run(), exitOk);
      expect(out.toString(), startsWith('The cadence packages are current.\nApp.build: the app builds.\n'));
      expect(File('${dir.path}/lib/a.dart').readAsStringSync(), contains('Reply.reject'));
    });

    test('if pub upgrade fails, gives 1 and runs no codemod', () async {
      expect(await run(code: 65, upgradeTo: {'cadence': '0.2.1'}), exitProblem);
      expect(err.toString(), 'cadence upgrade: dart pub upgrade gave 65.\npub output\n');
      expect(File('${dir.path}/lib/a.dart').readAsStringSync(), contains('Reply.reject'));
      expect(out.toString(), isEmpty);
    });

    test('with no lock file, says to run pub get', () async {
      await File('${dir.path}/pubspec.lock').delete();
      final nested = await Directory('${dir.path}/service').create();
      final code = await upgrade(
        parseCadenceConfig(shop).valueOrNull!,
        directory: nested,
        runner: FakeAppRunner(const Pass({})),
        out: out,
        err: err,
        step: (_, _) async => fail('no step'),
      );
      expect(code, exitProblem);
      expect(err.toString(), contains('there is no pubspec.lock with a cadence package. Run dart pub get first.'));
    });
  });

  test(
    'lockedVersions reads the lock file of the workspace above the service, and only the cadence packages',
    () async {
      final root = await Directory.systemTemp.createTemp('cadence_lock_');
      addTearDown(() => root.delete(recursive: true));
      await File(
        '${root.path}/pubspec.lock',
      ).writeAsString(_lock({'cadence': '0.1.9', 'cadence_test': '0.1.3', 'test': '1.2.0'}));
      final service = await Directory('${root.path}/notes_service').create();
      expect(lockedVersions(service), {'cadence': '0.1.9', 'cadence_test': '0.1.3'});
    },
  );
}
