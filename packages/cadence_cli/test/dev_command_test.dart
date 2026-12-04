import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/app_runner.dart';
import 'package:cadence_cli/src/dev_server.dart';
import 'package:cadence_cli/src/local_issuer_seed.dart';
import 'package:cadence_cli/src/mock_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/delete_folder.dart';
import 'support/fake_app_runner.dart';

void main() {
  late Directory dir;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    err = StringBuffer();
  });
  tearDown(() => deleteFolder(dir));

  Future<int> cli(String yaml, FakeAppRunner runner) async {
    await File('${dir.path}/cadence.yaml').writeAsString(yaml);
    return runCli(const ['dev'], directory: dir, out: StringBuffer(), err: err, runner: runner);
  }

  test('serves the dev runner, and gives its exit code', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}), exitCode: 1);
    expect(await cli(shop, runner), 1);
    final (name, source) = runner.runs.single;
    expect(name, 'dev');
    expect(source, contains("import 'package:shop_service/roots.dart' as root_library;"));
    expect(source, contains('await root_library.devRoot()'));
    expect(source, contains('_serve(app_library.buildShopApp, auth: auth_library.devAuthenticator);'));
    expect(source, contains('const security = SecurityPolicy.relaxed(environment: Environment.local);'));
    expect(source, contains("registerExtension('ext.cadence.rebuild'"));
    expect(source, contains('if (build is _BuildWithLogs<R, D>) return await build('));
    expect(source, contains('For text logs, give buildShopApp the argument LogPolicy? logs.'));
  });

  test('the runner serves the explorer at the namespace of the app', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    expect(await cli(shop, runner), exitOk);
    final source = runner.runs.single.$2;
    expect(source, contains(r"final base = '_${app.namespace}';"));
    expect(source, contains('namespace: app.namespace,'));
    expect(source, contains('_recordNamespace(app.namespace);'));
    expect(source, contains("File('.dart_tool/cadence/namespace')"));
  });

  test('with no auth.dev, makes each caller anonymous', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    final yaml = shop.substring(0, shop.indexOf('auth:'));
    expect(await cli(yaml, runner), exitOk);
    final source = runner.runs.single.$2;
    expect(source, contains('_serve(app_library.buildShopApp);'));
    expect(source, isNot(contains('auth_library')));
  });

  test('--clock-speed gives a fast clock to the dev root and the jobs', () async {
    for (final arguments in [
      ['dev', '--clock-speed', '60'],
      ['dev', '--clock-speed=60'],
    ]) {
      final runner = FakeAppRunner(const Pass(<String, Object?>{}));
      await File('${dir.path}/cadence.yaml').writeAsString(shop);
      expect(await runCli(arguments, directory: dir, out: StringBuffer(), err: err, runner: runner), exitOk);
      final source = runner.runs.single.$2;
      expect(source, contains('final Clock _clock = _SpeedClock(60);'));
      expect(source, contains('Function.apply(root_library.devRoot, const [], {#clock: _clock})'));
      expect(source, contains('maxSleep: Duration(microseconds: (60000000 / 60).round()),'));
    }
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    await cli(shop, runner);
    expect(runner.runs.single.$2, contains('const Clock _clock = Clock.system();'));
    expect(runner.runs.single.$2, contains('await root_library.devRoot()'));
  });

  test('--port gives the port to the runner, and PORT stays the default', () async {
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    for (final arguments in [
      ['dev', '--port', '9000'],
      ['dev', '--port=9000'],
    ]) {
      final runner = FakeAppRunner(const Pass(<String, Object?>{}));
      expect(await runCli(arguments, directory: dir, out: StringBuffer(), err: err, runner: runner), exitOk);
      expect(runner.environments.single, {'PORT': '9000'});
    }
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    expect(await cli(shop, runner), exitOk);
    expect(runner.environments.single, isEmpty);
  });

  test('a --clock-speed that is not a number larger than 0 gives 64', () async {
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    for (final arguments in [
      ['dev', '--clock-speed'],
      ['dev', '--clock-speed', 'fast'],
      ['dev', '--clock-speed', '0'],
      ['dev', '--clock-speed=-2'],
      ['dev', '--clock-speed', '2', '--clock-speed', '3'],
      ['dev', '--port', 'x'],
      ['dev', '--port', '70000'],
      ['dev', '--port'],
      ['routes', '--clock-speed', '2'],
    ]) {
      final code = await runCli(
        arguments,
        directory: dir,
        out: StringBuffer(),
        err: StringBuffer(),
        runner: FakeAppRunner(const Pass(<String, Object?>{})),
      );
      expect(code, exitUsage, reason: '$arguments');
    }
  });

  test(
    'with --clock-speed 60, a job of each minute runs about one time in each second',
    tags: 'e2e',
    () async {
      final service = shopDirectory.absolute;
      // The app is in a hidden folder of the shop. Thus `dart analyze` and `dart format` of the repository do not see
      // it while the test runs.
      final appFile = File('${service.path}/.dart_tool/cadence_test/dev_jobs_app.dart');
      final script = File('${service.path}/.dart_tool/cadence/dev_jobs_test.dart');
      await appFile.create(recursive: true);
      await appFile.writeAsString(_jobsApp);
      final config = CadenceConfig(
        app: FunctionRef(appFile.absolute.uri, 'buildJobsApp'),
        tooling: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'toolingRoot'),
        dev: FunctionRef(appFile.absolute.uri, 'jobsRoot'),
      );
      await script.parent.create(recursive: true);
      await script.writeAsString(devRunnerSource(config, devRoot: config.dev!, clockSpeed: 60));
      final socket = await ServerSocket.bind('localhost', 0);
      final port = socket.port;
      await socket.close();
      final out = StringBuffer();
      final server = DevServer(script, service, dart: Platform.resolvedExecutable, out: out, err: out, port: port);
      final running = server.run();
      try {
        // The compile of the runner is slow on a busy machine. Thus the test waits for the start of the server first,
        // and then gives the ticks their own time.
        Future<void> until(bool Function() done, Duration limit, String what) async {
          final watch = Stopwatch()..start();
          while (!done()) {
            if (watch.elapsed > limit) fail('$what in ${limit.inSeconds} s:\n$out');
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }

        await until(() => '$out'.contains('Clock: 60 seconds pass'), const Duration(minutes: 3), 'No start');
        await until(() => 'tick '.allMatches('$out').length >= 3, const Duration(seconds: 60), 'Fewer than 3 ticks');
        expect(out.toString(), contains('Clock: 60 seconds pass in each second'));
        expect(out.toString(), contains('Jobs: '));

        // The explorer shows the job, the runs of the workers, and a run of "Run now".
        final client = HttpClient();
        Future<Map<String, Object?>> json(String method, String path) async {
          final response = await (await client.open(method, 'localhost', port, path)).close();
          expect(response.statusCode, 200, reason: path);
          return jsonDecode(await response.transform(utf8.decoder).join()) as Map<String, Object?>;
        }

        try {
          final jobs = await json('GET', '/_cadence/api/jobs');
          final names = [for (final job in jobs['jobs']! as List<Object?>) (job! as Map<String, Object?>)['name']];
          expect(names, contains('tick'));
          final runs = [for (final run in jobs['runs']! as List<Object?>) run! as Map<String, Object?>];
          expect(runs.where((run) => run['name'] == 'tick' && run['state'] == 'done'), isNotEmpty);
          final now = await json('POST', '/_cadence/api/jobs/tick/run');
          expect((now['name'], now['state']), ('tick', 'done'));
        } finally {
          client.close(force: true);
        }
      } finally {
        server.stop();
        await running;
        if (appFile.existsSync()) await appFile.delete();
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'a runner that does not compile stops cadence dev with its exit code, and no error escapes',
    tags: 'e2e',
    () async {
      final script = File('${dir.path}/broken.dart');
      await script.writeAsString('void main() { this is not dart }');
      for (var run = 0; run < 3; run++) {
        final escaped = <Object>[];
        final code = await runZonedGuarded(
          () =>
              DevServer(script, dir, dart: Platform.resolvedExecutable, out: StringBuffer(), err: StringBuffer()).run(),
          (error, _) => escaped.add(error),
        );
        // Wait for the connection to the VM service, which can fail after the runner stops.
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(code, isNot(0), reason: 'run $run');
        expect(escaped, isEmpty, reason: 'run $run');
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('with no dev root, gives 78', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    const yaml =
        'app: package:shop_service/build_shop_app.dart#buildShopApp\n'
        'roots:\n  tooling: package:shop_service/roots.dart#toolingRoot\n';
    expect(await cli(yaml, runner), exitConfig);
    expect(err.toString(), contains('cadence.required at /roots/dev'));
    expect(runner.runs, isEmpty);
  });

  test('--auth local gives the local issuer to the function of auth.local', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    final code = await runCli(
      const ['dev', '--auth', 'local'],
      directory: dir,
      out: StringBuffer(),
      err: err,
      runner: runner,
    );
    expect(code, exitOk);
    final source = runner.runs.single.$2;
    final seed = (await localIssuerSeed(dir)).valueOrNull!;
    expect(source, contains("import 'package:cadence_auth/cadence_auth.dart' as cadence_auth;"));
    expect(source, contains("audience: 'cadence-dev', seed: _localSeed()"));
    expect(source, contains(jsonEncode(localIssuerFile(dir).absolute.path)));
    expect(source, isNot(contains('$seed')), reason: 'the source of the runner does not hold the seed');
    expect(source, contains('auth: (root) => auth_library.localAuthenticator(root, _issuer)'));
  });

  test('--auth local with no auth.local gives 78, and --auth with another value gives 64', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    final yaml = shop.substring(0, shop.indexOf('  local:'));
    await File('${dir.path}/cadence.yaml').writeAsString(yaml);
    expect(
      await runCli(const ['dev', '--auth=local'], directory: dir, out: StringBuffer(), err: err, runner: runner),
      exitConfig,
    );
    expect(err.toString(), contains('cadence.required at /auth/local'));
    expect(
      await runCli(const ['dev', '--auth', 'oidc'], directory: dir, out: StringBuffer(), err: err, runner: runner),
      exitUsage,
    );
  });

  group('the example shop with the dev root', tags: 'e2e', () {
    final service = shopDirectory.absolute;
    final appFile = File('${service.path}/lib/cadence_dev_test_app.dart');
    final script = File('${service.path}/.dart_tool/cadence/dev_test.dart');
    late int port;
    late StringBuffer out;
    late DevServer server;
    late Future<int> running;
    late HttpClient client;

    // The app function of the test. Only this test imports the file, so a change does not break other tests.
    Future<void> writeApp(
      String body, {
      String marker = 'class DevTestMarker {}',
      String returns = 'Checked<App<ShopRoot, ShopDeps>>',
    }) => appFile.writeAsString('''
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_service/shop_service.dart';

$returns buildDevTestApp(
  ShopRoot root, {
  required Authenticator<ShopDeps> auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) $body

$marker
''');

    const builds = '=> buildShopApp(root, auth: auth, security: security, logs: logs);';

    Future<void> until(String line, {int from = 0}) async {
      for (var wait = 0; !out.toString().substring(from).contains(line); wait++) {
        if (wait > 1200) {
          fail('No line "$line" in:\n$out');
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    Future<int> status(String method, String path, {String? token}) async {
      final request = await client.open(method, 'localhost', port, path);
      if (token != null) request.headers.set('authorization', 'Bearer $token');
      if (method == 'POST') {
        request.headers.contentType = .json;
        request.write('{}');
      }
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    }

    setUp(() async {
      await writeApp(builds);
      final config = CadenceConfig(
        app: FunctionRef(Uri.parse('package:shop_service/cadence_dev_test_app.dart'), 'buildDevTestApp'),
        tooling: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'toolingRoot'),
        dev: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'devRoot'),
        devAuth: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'devAuthenticator'),
      );
      await script.parent.create(recursive: true);
      await script.writeAsString(devRunnerSource(config, devRoot: config.dev!));
      final socket = await ServerSocket.bind('localhost', 0);
      port = socket.port;
      await socket.close();
      out = StringBuffer();
      server = DevServer(script, service, dart: Platform.resolvedExecutable, out: out, err: out, port: port);
      running = server.run();
      client = HttpClient();
    });

    tearDown(() async {
      client.close(force: true);
      server.stop();
      await running;
      if (appFile.existsSync()) await appFile.delete();
    });

    test(
      'serves with the relaxed security and the authenticator of auth.dev',
      () async {
        await until('Listening on');
        // The relaxed security gives a startup warning.
        expect(out.toString(), contains('/settings/security'));
        expect(await status('GET', '/products/prd_1'), 200);
        // The caller is a publisher, so the request gets to the body, and the empty body gives 400.
        expect(await status('POST', '/products', token: 'local-publisher'), 422);
        // The app function takes the log policy of cadence dev, so the summary lines are text.
        await until(' GET /products/prd_1 ');
        expect(out.toString(), isNot(contains('For text logs')));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'serves an async app function, for example one that loads the messages of the languages',
      () async {
        await until('Listening on');
        final mark = out.length;
        await writeApp(
          'async => buildShopApp(root, auth: auth, security: security, logs: logs);',
          returns: 'Future<Checked<App<ShopRoot, ShopDeps>>>',
        );
        await until('cadence dev: reloaded.', from: mark);
        expect(out.toString().substring(mark), isNot(contains('does not compile')));
        expect(await status('GET', '/products/prd_1'), 200);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'reloads on a change, and keeps the old app when the app does not build or the code does not compile',
      () async {
        await until('Listening on');
        var mark = out.length;
        await writeApp('$builds // A change.');
        await until('cadence dev: reloaded.', from: mark);

        mark = out.length;
        await writeApp("=> Fail(Issues.single(const Required(), hint: const Because('a test failure')));");
        await until('the app did not build, so the old app continues to serve', from: mark);
        expect(out.toString().substring(mark), contains('  - cadence.required: a test failure'));
        expect(await status('GET', '/products/prd_1'), 200);

        mark = out.length;
        await writeApp('=> buildShopApp(root, auth: auth, security: security'); // No ');'.
        await until('the code does not compile, so the old app continues to serve', from: mark);
        expect(out.toString().substring(mark), contains('cadence_dev_test_app.dart'));
        expect(await status('GET', '/products/prd_1'), 200);

        mark = out.length;
        await writeApp(builds);
        await until('cadence dev: reloaded.', from: mark);
        expect(await status('GET', '/products/prd_1'), 200);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'starts the runner again when the VM cannot reload a change',
      () async {
        await until('Listening on');
        final mark = out.length;
        // A hot reload cannot change a class into an enum.
        await writeApp(builds, marker: 'enum DevTestMarker { a }');
        await until('so the runner starts again', from: mark);
        await until('Listening on', from: mark);
        expect(await status('GET', '/products/prd_1'), 200);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'records each request, prints a link to the trace of a failure, and serves the explorer',
      () async {
        Future<(int, String, HttpHeaders)> get(String path) async {
          final request = await client.get('localhost', port, path);
          final response = await request.close();
          final body = await response.transform(utf8.decoder).join();
          return (response.statusCode, body, response.headers);
        }

        // The two lines can come in two parts of the output, so wait for the second line.
        await until('Explorer: http://localhost:$port/_cadence');
        final mark = out.length;
        expect(await status('GET', '/products/prd_missing'), 404);
        await until('GET /products/prd_missing 404: http://localhost:$port/_cadence/traces/', from: mark);

        final (listed, body, _) = await get('/_cadence/api/requests');
        expect(listed, 200);
        final requests = (jsonDecode(body) as Map<String, Object?>)['requests']! as List<Object?>;
        final summary = requests.first! as Map<String, Object?>;
        expect((summary['endpoint'], summary['status']), ('GetProduct', 404));

        final (traced, trace, _) = await get('/_cadence/api/traces/${summary['requestId']}');
        expect(traced, 200);
        expect((jsonDecode(trace) as Map<String, Object?>)['status'], 404);

        for (final path in [
          '/_cadence',
          '/_cadence/',
          '/_cadence/traces/${summary['requestId']}',
          for (final view in ['routes', 'contracts', 'jobs', 'outbox']) '/_cadence/$view',
        ]) {
          final (code, page, headers) = await get(path);
          expect(code, 200, reason: path);
          expect(page, contains('cadence explorer'), reason: path);
          expect(headers.contentType?.mimeType, 'text/html', reason: path);
          expect(headers.value('content-security-policy'), isNotNull, reason: path);
        }
        final (script, _, scriptHeaders) = await get('/_cadence/explorer.js');
        expect((script, scriptHeaders.contentType?.mimeType), (200, 'text/javascript'));
        expect((await get('/_cadence/explorer.css')).$1, 200);
        final (_, routes, _) = await get('/_cadence/api/routes');
        expect(routes, contains('"endpoint":"GetProduct"'));
        final (_, contracts, _) = await get('/_cadence/api/contracts');
        expect((jsonDecode(contracts) as Map<String, Object?>).keys, contains('GetProduct'));
        final (_, jobs, _) = await get('/_cadence/api/jobs');
        expect((jsonDecode(jobs) as Map<String, Object?>).keys, containsAll(['jobs', 'runs']));
        final (_, outbox, _) = await get('/_cadence/api/outbox');
        expect((jsonDecode(outbox) as Map<String, Object?>).keys, ['entries']);
        // cadence explain and cadence trace use the explorer of the dev server.
        final url = 'http://localhost:$port';
        final text = StringBuffer();
        expect(await runCli(['explain', 'GET', '/products/prd_1', '--url', url], out: text, err: text), exitOk);
        expect(text.toString(), contains('The request gets to the handler.'));
        expect(text.toString(), contains('204 at handle · GetProduct'));
        text.clear();
        expect(await runCli(['explain', 'GET', '/products/prd_1?include=x', '--url', url], out: text, err: text), 1);
        expect(text.toString(), contains('A step stops the request before the handler.'));
        text.clear();
        final id = '${summary['requestId']}';
        expect(await runCli(['trace', id, '--url', url], out: text, err: text), exitOk);
        expect(text.toString(), contains('404 at '));
        expect(text.toString(), contains('request $id'));
        final (explainPage, _, _) = await get('/_cadence/explain');
        expect(explainPage, 200);
        // The explorer does not record its own requests.
        final (_, again, _) = await get('/_cadence/api/requests');
        expect((jsonDecode(again) as Map<String, Object?>)['requests'], hasLength(requests.length));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  test(
    'with --auth local, the example shop accepts a token of cadence token',
    tags: 'e2e',
    () async {
      final service = shopDirectory.absolute;
      final config = (await CadenceConfig.load(directory: service)).valueOrNull!;
      expect(await localIssuerSeed(service), isA<Pass<List<int>>>());
      final script = File('${service.path}/.dart_tool/cadence/dev_local_test.dart');
      await script.parent.create(recursive: true);
      await script.writeAsString(
        devRunnerSource(
          config,
          devRoot: config.dev!,
          localAuth: (authenticator: config.localAuth!, seedFile: localIssuerFile(service)),
        ),
      );
      final socket = await ServerSocket.bind('localhost', 0);
      final port = socket.port;
      await socket.close();
      final out = StringBuffer();
      final server = DevServer(script, service, dart: Platform.resolvedExecutable, out: out, err: out, port: port);
      final running = server.run();
      final client = HttpClient();

      Future<String> tokenFor(String subject) async {
        final text = StringBuffer();
        final arguments = ['token', '--sub', subject, '--scope', 'products:write'];
        expect(await runCli(arguments, directory: service, out: text, err: text), exitOk);
        return text.toString().trim();
      }

      Future<int> create({String? token}) async {
        final request = await client.post('localhost', port, '/products');
        if (token != null) request.headers.set('authorization', 'Bearer $token');
        request.headers.contentType = .json;
        request.write('{}');
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }

      try {
        for (var wait = 0; !out.toString().contains('Listening on'); wait++) {
          if (wait > 1200) {
            fail('The server did not start:\n$out');
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(out.toString(), contains('Local issuer: http://localhost:8787, audience cadence-dev.'));
        expect(await create(), 401);
        // The caller is a publisher, so the request gets to the body, and the empty body gives 400.
        expect(await create(token: await tokenFor('usr_publisher')), 422);
        // The token is correct, but the subject is not a staff user.
        expect(await create(token: await tokenFor('usr_nobody')), 403);
        // The old fixed tokens of auth.dev are not correct JWTs.
        expect(await create(token: 'local-publisher'), 401);
      } finally {
        client.close(force: true);
        server.stop();
        await running;
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  // The mock server watches the example shop, as the dev server does. The tests above write files in the shop. Thus
  // the group is in this file: the test files run at the same time, but the tests of one file do not.
  group('cadence mock with the example shop', tags: 'e2e', () {
    final service = shopDirectory.absolute;
    final script = File('${service.path}/.dart_tool/cadence/mock_test.dart');
    late int port;
    late StringBuffer out;
    late DevServer server;
    late Future<int> running;
    late HttpClient client;

    Future<void> until(String line) async {
      for (var wait = 0; !out.toString().contains(line); wait++) {
        if (wait > 1200) fail('No line "$line" in:\n$out');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    Future<(int, Object?, HttpHeaders)> send(
      String method,
      String path, {
      Map<String, String> headers = const {},
      Object? body,
    }) async {
      final request = await client.open(method, 'localhost', port, path);
      headers.forEach(request.headers.set);
      if (body != null) {
        request.headers.contentType = .json;
        request.write(jsonEncode(body));
      }
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      return (response.statusCode, text.isEmpty ? null : jsonDecode(text), response.headers);
    }

    setUp(() async {
      final config = CadenceConfig(
        app: FunctionRef(Uri.parse('package:shop_service/build_shop_app.dart'), 'buildShopApp'),
        tooling: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'toolingRoot'),
        devAuth: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'devAuthenticator'),
      );
      await script.parent.create(recursive: true);
      await script.writeAsString(mockRunnerSource(config, seed: 3, cors: 'http://localhost:3000'));
      final socket = await ServerSocket.bind('localhost', 0);
      port = socket.port;
      await socket.close();
      out = StringBuffer();
      server = DevServer(script, service, dart: Platform.resolvedExecutable, out: out, err: out, port: port);
      running = server.run();
      client = HttpClient();
    });

    tearDown(() async {
      client.close(force: true);
      server.stop();
      await running;
    });

    test(
      'serves a documented response, Prefer chooses an other status, and a wrong request gets 422',
      () async {
        await until('Listening on');
        final (status, body, _) = await send('GET', '/products/prd_1');
        expect(status, 200);
        expect((body! as Map<String, Object?>).keys, containsAll(['id', 'name', 'price']));

        final (missing, problem, _) = await send('GET', '/products/prd_1', headers: {'prefer': 'code=404'});
        expect((missing, (problem! as Map<String, Object?>)['status']), (404, 404));

        final publisher = {'authorization': 'Bearer local-publisher', 'idempotency-key': 'key-1'};
        final (invalid, _, _) = await send('POST', '/products', headers: publisher, body: <String, Object?>{});
        expect(invalid, 422);

        final (preflight, _, headers) = await send(
          'OPTIONS',
          '/products/prd_1',
          headers: {
            'origin': 'http://localhost:3000',
            'access-control-request-method': 'GET',
            'access-control-request-headers': 'prefer',
          },
        );
        expect(preflight, 204);
        expect(headers.value('access-control-allow-headers'), contains('prefer'));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}

/// An app of the shop with a job that runs each minute, and a dev root that takes the clock. Only the test of
/// the clock speed imports the file.
const _jobsApp = r'''
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';

late FakeJobStore _store;

Future<Checked<ShopRoot>> jobsRoot({Clock clock = const Clock.system()}) {
  _store = FakeJobStore(now: clock.now);
  return localRoot();
}

Checked<App<ShopRoot, ShopDeps>> buildJobsApp(
  ShopRoot root, {
  required Authenticator<ShopDeps> auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
}) => App.build<ShopRoot, ShopDeps>(
  routes: shopRoutes,
  root: root,
  work: shopWork,
  unbound: ShopDeps.unbound,
  idempotency: IdempotencyKeys(store: (deps) => deps.idempotency),
  effects: EffectHandling(registry: shopEffects, outbox: (deps) => deps.outbox),
  jobs: Jobs(registry: JobRegistry([
    ScheduledJob<ShopDeps>(name: 'tick', schedule: const Schedule.every(Duration(minutes: 1)), create: (_) => const _Tick()),
  ]), store: (_) => _store),
  authenticator: auth,
  security: security,
  paging: MkApp.testPaging,
);

final class _Tick extends JobHandler<DateTime> {
  const _Tick();

  @override
  Future<Checked<JobOutcome>> run(DateTime slot, JobContext ctx) async {
    print('tick ${slot.toIso8601String()}');
    return const Pass(JobOutcome.done());
  }
}
''';
