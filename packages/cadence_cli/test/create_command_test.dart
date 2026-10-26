import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The packages of this workspace, by name, with their folders. The cadence packages are not on pub.dev.
Map<String, String> _workspacePackages() => {
  for (final entity in Directory('..').listSync())
    if (entity is Directory && File('${entity.path}/pubspec.yaml').existsSync())
      entity.uri.pathSegments.where((part) => part.isNotEmpty).last: entity.absolute.path.replaceAll(r'\', '/'),
};

void main() {
  late Directory directory;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('cadence_create_');
    out = StringBuffer();
    err = StringBuffer();
  });

  tearDown(() => directory.delete(recursive: true));

  test('parse reads the name and the runtime, and refuses wrong options', () {
    final options = CreateOptions.parse(['my_notes', '--runtime', 'shelf'])!;
    expect((options.name, options.runtime), ('my_notes', 'shelf'));
    expect(CreateOptions.parse(['my_notes'])!.runtime, 'shelf');
    expect(CreateOptions.parse(['--runtime=lambda', 'x'])!.runtime, 'lambda');
    expect(CreateOptions.parse(['x', '--db', 'postgres'])!.db, 'postgres');
    expect(CreateOptions.parse(['x', '--db=postgres'])!.db, 'postgres');
    expect(CreateOptions.parse(['x'])!.db, isNull);
    expect(CreateOptions.parse(['x', '--runtime', 'lambda', '--infra', 'cdk'])!.infra, 'cdk');
    expect(CreateOptions.parse(['x', '--cadence-path', '../cadence'])!.cadencePath, '../cadence');
    expect(CreateOptions.parse(['x', '--cadence-path=c'])!.cadencePath, 'c');
    expect(CreateOptions.parse(['x'])!.cadencePath, isNull);
    for (final arguments in [
      <String>[],
      ['a', 'b'],
      ['a', '--db'],
      ['a', '--runtime'],
      ['a', '--runtime='],
      ['a', '--db='],
      ['a', '--db', 'postgres', '--db', 'postgres'],
      ['a', '--infra', 'cdk'],
      ['a', '--runtime', 'lambda', '--infra', 'pulumi'],
      ['a', '--cadence-path'],
      ['a', '--cadence-path='],
    ]) {
      expect(CreateOptions.parse(arguments), isNull, reason: '$arguments');
    }
  });

  test('a wrong name or a runtime with no template gives 64, and writes no file', () async {
    Future<int> run(List<String> arguments) =>
        runCli(['create', ...arguments], directory: directory, out: out, err: err);
    expect(await run(['MyNotes']), exitUsage);
    expect('$err', contains('the name MyNotes is not snake case'));
    expect(await run(['notes', '--runtime', 'vercel']), exitUsage);
    expect(
      '$err',
      contains(
        'no template for the runtime vercel. The templates are: shelf, shelf with --db postgres, dart_frog, lambda, server, relic.',
      ),
    );
    expect(await run(['notes', '--db', 'mysql']), exitUsage);
    expect('$err', contains('no template for the runtime shelf with --db mysql.'));
    expect(await run(['notes', '--color']), exitUsage);
    expect(await run(['notes', '--cadence-path', directory.path]), exitUsage);
    expect('$err', contains('is not a checkout of cadence: it has no packages/cadence/pubspec.yaml.'));
    expect(directory.listSync(), isEmpty);
  });

  test('checkoutPackages gives the absolute path of each package of the checkout, by its name', () {
    final packages = checkoutPackages('../..').valueOrNull!;
    expect(packages.keys, containsAll(['cadence', 'cadence_contract', 'cadence_shelf', 'cadence_test']));
    expect(packages['cadence'], endsWith('/packages/cadence'));
    expect(packages['cadence'], isNot(contains(r'\')));
    expect(Directory(packages['cadence']!).isAbsolute, isTrue);
  });

  test(
    'cadence create --cadence-path writes a project on the packages of the checkout, and its tests pass',
    () async {
      final code = await runCli(
        ['create', 'my_notes', '--cadence-path', Directory('../..').absolute.path],
        directory: directory,
        out: out,
        err: err,
      );
      expect(code, exitOk, reason: '$err');
      final workspace = File('${directory.path}/my_notes/pubspec.yaml').readAsStringSync();
      expect(workspace, contains('dependency_overrides:'));
      expect(workspace, contains(RegExp(r'cadence_shelf:\n    path: .*/packages/cadence_shelf')));
      final tested = await dartStep(['test'], '${directory.path}/my_notes/my_notes_service');
      expect(tested.valueOrNull?.$1, 0, reason: '${tested.valueOrNull?.$2}');
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('a folder that is not empty, or a step that fails, gives 1', () async {
    File('${directory.path}/notes/keep.txt').createSync(recursive: true);
    expect(
      await create(
        const CreateOptions(name: 'notes'),
        directory: directory,
        out: out,
        err: err,
      ),
      exitProblem,
    );
    expect('$err', contains('is not empty'));

    final ran = <List<String>>[];
    Future<Checked<(int, String)>> failing(List<String> arguments, String folder) async {
      ran.add(arguments);
      return const Pass((65, 'no network'));
    }

    final code = await create(
      const CreateOptions(name: 'other'),
      directory: directory,
      out: out,
      err: err,
      step: failing,
    );
    expect(code, exitProblem);
    expect(ran, [
      ['pub', 'get'],
    ]);
    expect('$err', contains('dart pub get gave 65.\nno network'));
  });

  for (final (runtime, db, infra) in [
    ('shelf', null, null),
    ('shelf', 'postgres', null),
    ('dart_frog', null, null),
    ('lambda', null, 'terraform'),
    ('server', null, null),
    ('relic', null, null),
  ]) {
    test(
      'a new $runtime project${db == null ? '' : ' with --db $db'} passes cadence check and dart test on the first run',
      () async {
        final code = await create(
          CreateOptions(name: 'my_notes', runtime: runtime, db: db, infra: infra),
          directory: directory,
          out: out,
          err: err,
          overrides: _workspacePackages(),
          offline: true,
        );
        expect(code, exitOk, reason: '$err');
        expect('$out', allOf(contains('Ran dart pub get --offline.'), contains('cd my_notes/my_notes_service')));
        final service = Directory('${directory.path}/my_notes/my_notes_service');

        final checkOut = StringBuffer();
        final checkErr = StringBuffer();
        expect(
          await runCli(['check'], directory: service, out: checkOut, err: checkErr),
          exitOk,
          reason: '$checkOut$checkErr',
        );

        final analyzed = await dartStep(['analyze', '--fatal-infos'], '${directory.path}/my_notes');
        expect(analyzed.valueOrNull?.$1, 0, reason: '${analyzed.valueOrNull?.$2}');
        final tested = await dartStep(['test'], service.path);
        expect(tested.valueOrNull?.$1, 0, reason: '${tested.valueOrNull?.$2}');
        if (db != null) expect(File('${service.path}/lib/notes/pg_note_store.dart').existsSync(), isTrue);
        if (runtime == 'lambda') {
          expect(File('${service.path}/bin/bootstrap.dart').existsSync(), isTrue);
          expect(File('${service.path}/bin/server.dart').existsSync(), isFalse);
          expect(File('${service.path}/infra/cadence.infra.json').existsSync(), isTrue);
          expect(File('${service.path}/infra/cadence_infra.tf').existsSync(), isTrue);
          final binary = '${service.path}/build/bootstrap${Platform.isWindows ? '.exe' : ''}';
          await Directory('${service.path}/build').create();
          final compiled = await dartStep(['compile', 'exe', 'bin/bootstrap.dart', '-o', binary], service.path);
          expect(compiled.valueOrNull?.$1, 0, reason: '${compiled.valueOrNull?.$2}');
          final api = MkRuntimeApiServer();
          final started = await api.start();
          expect(started.isPass, isTrue);
          final process = await Process.start(binary, const [], environment: {'AWS_LAMBDA_RUNTIME_API': api.api!});
          addTearDown(() async {
            process.kill();
            await api.stop();
          });
          final id = api.enqueue({
            'version': '2.0',
            'routeKey': r'$default',
            'rawPath': '/notes/nte_1',
            'rawQueryString': '',
            'headers': {'accept': 'application/json', 'host': 'api.example.com'},
            'requestContext': {
              'http': {'method': 'GET', 'path': '/notes/nte_1', 'protocol': 'HTTP/1.1', 'sourceIp': '203.0.113.7'},
              'requestId': 'req-1',
              'routeKey': r'$default',
              'stage': r'$default',
            },
            'isBase64Encoded': false,
          });
          final answered = (await api.result(id)).valueOrNull;
          expect(answered?.payload, isA<Map<String, Object?>>().having((p) => p['statusCode'], 'statusCode', 200));
        }
        if (runtime == 'relic') {
          expect(File('${service.path}/pubspec.yaml').readAsStringSync(), contains('cadence_relic:'));
          expect(File('${service.path}/bin/server.dart').readAsStringSync(), contains('serveRelic('));
        }
        if (runtime == 'server') {
          expect(File('${service.path}/pubspec.yaml').readAsStringSync(), contains('cadence_server:'));
          expect(File('${service.path}/test/server_test.dart').existsSync(), isTrue);
        }
        if (runtime == 'dart_frog') {
          expect(File('${service.path}/routes/notes/[noteId].dart').existsSync(), isTrue);
          expect(File('${service.path}/bin/server.dart').existsSync(), isFalse);
        }
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }
}
