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

/// The lines of the dev runner of the shop, with the dev root and the dev authenticator.
final _devRunnerLines = [
  contains("import 'package:shop_service/roots.dart' as root_library;"),
  contains('await root_library.devRoot()'),
  contains('_serve(app_library.buildShopApp, auth: auth_library.devAuthenticator);'),
  contains('const security = SecurityPolicy.relaxed(environment: Environment.local);'),
  contains("registerExtension('ext.cadence.rebuild'"),
  contains('if (build is _BuildWithLogs<R, D>) return await build('),
  contains('For text logs, give buildShopApp the argument LogPolicy? logs.'),
  // The limits of the connections of `serveShelf`.
  contains('ServerTimeouts.standard.applyTo(server);'),
  contains('connections: connections,'),
  contains('unreadWait = value.unreadBodyWait;'),
];

/// The paths of the views of the explorer.
const _explorerViews = ['/_cadence/routes', '/_cadence/contracts', '/_cadence/jobs', '/_cadence/outbox'];

/// Gives a port that no server uses now.
Future<int> _freePort() async {
  final socket = await ServerSocket.bind('localhost', 0);
  final port = socket.port;
  await socket.close();
  return port;
}

/// Waits until [done] is true.
///
/// If the time is more than [limit], fails the test with [what] and the output in [out].
Future<void> _until(
  bool Function() done, {
  required Duration limit,
  required String what,
  required StringBuffer out,
}) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed > limit) fail('$what in ${limit.inSeconds} s:\n$out');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

/// Writes [appFile] with the app of the jobs, and a dev runner of the app with a clock speed of 60. Gives the runner.
Future<File> _writeJobsRunner(Directory service, File appFile) async {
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
  return script;
}

/// Writes a dev runner of the shop in [service] with the local issuer of `auth.local`. Gives the runner.
Future<File> _writeLocalAuthRunner(Directory service) async {
  final config = (await loadCadenceConfig(directory: service)).valueOrNull!;
  final script = File('${service.path}/.dart_tool/cadence/dev_local_test.dart');
  await script.parent.create(recursive: true);
  await script.writeAsString(
    devRunnerSource(
      config,
      devRoot: config.dev!,
      localAuth: (authenticator: config.localAuth!, seedFile: localIssuerFile(service)),
    ),
  );
  return script;
}

/// Gives the decoded JSON body of a request to [path] of the server at [port]. Expects the status 200.
Future<Map<String, Object?>> _json(HttpClient client, int port, String path, {String method = 'GET'}) async {
  final response = await (await client.open(method, 'localhost', port, path)).close();
  expect(response.statusCode, 200, reason: path);
  return jsonDecode(await response.transform(utf8.decoder).join()) as Map<String, Object?>;
}

/// Expects that the explorer at [port] shows the job, the runs of the workers, and a run of "Run now".
Future<void> _expectTickInExplorer(int port) async {
  final client = HttpClient();
  try {
    final jobs = await _json(client, port, '/_cadence/api/jobs');
    expect((jobs['jobs']! as List<Object?>).map((job) => (job! as Map<String, Object?>)['name']), contains('tick'));
    final runs = (jobs['runs']! as List<Object?>).cast<Map<String, Object?>>();
    expect(runs.where((run) => run['name'] == 'tick' && run['state'] == 'done'), isNotEmpty);
    final now = await _json(client, port, '/_cadence/api/jobs/tick/run', method: 'POST');
    expect((now['name'], now['state']), ('tick', 'done'));
  } finally {
    client.close(force: true);
  }
}

/// Writes the [runner] of dev or mock for the shop in [service] as the file [name], with no `auth.dev`. Gives the file.
Future<File> _writeAnonymousRunner(Directory service, String name, String Function(CadenceConfig config) runner) async {
  final config = CadenceConfig(
    app: FunctionRef(Uri.parse('package:shop_service/build_shop_app.dart'), 'buildShopApp'),
    tooling: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'toolingRoot'),
    dev: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'devRoot'),
  );
  final script = File('${service.path}/.dart_tool/cadence/$name');
  await script.parent.create(recursive: true);
  await script.writeAsString(runner(config));
  return script;
}

/// Serves the [script] of [service] on a free port, and gives the port and the output to [body]. Then stops it.
///
/// The runner also gets the variables of [environment].
Future<void> _serving(
  Directory service,
  File script,
  Future<void> Function(int port, StringBuffer out) body, {
  Map<String, String> environment = const {},
}) async {
  final port = await _freePort();
  final out = StringBuffer();
  final server = DevServer(
    script,
    service,
    dart: Platform.resolvedExecutable,
    out: out,
    err: out,
    port: port,
    environment: environment,
  );
  final running = server.run();
  try {
    await _until(
      () => '$out'.contains('Listening on'),
      limit: const Duration(minutes: 1),
      what: 'The server did not start',
      out: out,
    );
    await body(port, out);
  } finally {
    server.stop();
    await running;
  }
}

/// The app file of the socket test in the showcase. The comment [marker] lets a test change the file.
String _socketApp(String marker) =>
    '''
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:showcase_service/showcase_service.dart';

ShowcaseRoot devSocketRoot() => ShowcaseRoot();

Checked<App<ShowcaseRoot, ShowcaseRoot>> buildDevSocketApp(
  ShowcaseRoot root, {
  required Authenticator<ShowcaseRoot> auth,
  required SecurityPolicy security,
}) => buildShowcaseApp(root);

// $marker
''';

/// Opens the chat socket of the showcase at [port] as `usr_ada`, sends [text], and expects the answer.
///
/// Gives the socket, which stays open, and the iterator of its messages. Read the iterator to see the close.
Future<(WebSocket, StreamIterator<Object?>)> _chat(int port, String text) async {
  final socket = await WebSocket.connect(
    'ws://localhost:$port/chat/lobby',
    headers: {'authorization': 'Bearer usr_ada'},
  );
  final answers = StreamIterator(socket);
  socket.add(jsonEncode({'text': text}));
  expect(await answers.moveNext().timeout(const Duration(seconds: 10)), isTrue);
  expect(jsonDecode(answers.current as String), {'text': 'usr_ada in lobby: $text'});
  return (socket, answers);
}

/// Gives an IPv4 address of this machine that is not a loopback address, or `null` if the machine has none.
Future<String?> _networkAddress() async {
  final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
  final addresses = [
    for (final interface in interfaces)
      for (final address in interface.addresses)
        if (!address.isLoopback && !address.isLinkLocal) address.address,
  ];
  return addresses.firstOrNull;
}

/// Sends a GET to [path] of the server at [host] and [port]. Gives the status.
Future<int> _statusAt(HttpClient client, String host, int port, String path) async {
  final response = await (await client.get(host, port, path)).close();
  await response.drain<void>();
  return response.statusCode;
}

/// Gives a token of `cadence token` in [service] for [subject], with the scope products:write.
Future<String> _tokenFor(Directory service, String subject) async {
  final text = StringBuffer();
  final arguments = ['token', '--sub', subject, '--scope', 'products:write'];
  expect(await runCli(arguments, directory: service, out: text, err: text), exitOk);
  return text.toString().trim();
}

/// Sends a POST with an empty body to /products of the server at [port], with the bearer [token]. Gives the status.
Future<int> _createProduct(HttpClient client, int port, {String? token}) async {
  final request = await client.post('localhost', port, '/products');
  if (token != null) request.headers.set('authorization', 'Bearer $token');
  request.headers.contentType = .json;
  request.write('{}');
  final response = await request.close();
  await response.drain<void>();
  return response.statusCode;
}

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
    expect(runner.runs.single.$1, 'dev');
  });

  test('the dev runner builds the app of the shop with the dev root and the dev authenticator', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    await cli(shop, runner);
    expect(runner.runs.single.$2, allOf(_devRunnerLines));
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
    expect(source, contains('auth?.call(root) ?? _Anonymous<D>()'));
    expect(source, contains('cadence.yaml has no auth.dev, so each caller is anonymous.'));
  });

  for (final arguments in [
    ['dev', '--clock-speed', '60'],
    ['dev', '--clock-speed=60'],
  ]) {
    test('${arguments.join(' ')} gives a fast clock to the dev root and the jobs', () async {
      final runner = FakeAppRunner(const Pass(<String, Object?>{}));
      await File('${dir.path}/cadence.yaml').writeAsString(shop);
      expect(await runCli(arguments, directory: dir, out: StringBuffer(), err: err, runner: runner), exitOk);
      expect(
        runner.runs.single.$2,
        allOf(
          contains('final Clock _clock = _SpeedClock(60);'),
          contains('Function.apply(root_library.devRoot, const [], {#clock: _clock})'),
          contains('maxSleep: Duration(microseconds: (60000000 / 60).round()),'),
        ),
      );
    });
  }

  test('with no --clock-speed, the dev root gets the clock of the system', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    await cli(shop, runner);
    expect(
      runner.runs.single.$2,
      allOf(contains('const Clock _clock = Clock.system();'), contains('await root_library.devRoot()')),
    );
  });

  for (final arguments in [
    ['dev', '--port', '9000'],
    ['dev', '--port=9000'],
  ]) {
    test('${arguments.join(' ')} gives the port to the runner', () async {
      await File('${dir.path}/cadence.yaml').writeAsString(shop);
      final runner = FakeAppRunner(const Pass(<String, Object?>{}));
      expect(await runCli(arguments, directory: dir, out: StringBuffer(), err: err, runner: runner), exitOk);
      expect(runner.environments.single, {'PORT': '9000'});
    });
  }

  test('with no --port, PORT stays the default', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    expect(await cli(shop, runner), exitOk);
    expect(runner.environments.single, isEmpty);
  });

  // Runs `cadence` with the [arguments] and the [environment] in the folder of the shop. Gives the exit code.
  Future<int> devWith(
    List<String> arguments,
    FakeAppRunner runner, {
    Map<String, String> environment = const {},
  }) async {
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    return runCli(arguments, directory: dir, out: StringBuffer(), err: err, runner: runner, environment: environment);
  }

  for (final host in ['localhost', '127.0.0.1', '::1']) {
    test('--host $host is a loopback host, so it needs no --expose', () async {
      final runner = FakeAppRunner(const Pass(<String, Object?>{}));
      expect(await devWith(['dev', '--host', host], runner), exitOk);
      expect(runner.environments.single, {'HOST': host});
    });
  }

  for (final (arguments, environment) in [
    (['dev', '--host', '0.0.0.0'], <String, String>{}),
    (['dev', '--host=192.168.1.20'], <String, String>{}),
    (['dev', '--host', 'devbox.local'], <String, String>{}),
    (['dev'], {'HOST': '0.0.0.0'}),
  ]) {
    test('${arguments.join(' ')} with $environment and no --expose does not start, and gives 64', () async {
      final runner = FakeAppRunner(const Pass(<String, Object?>{}));
      expect(await devWith(arguments, runner, environment: environment), exitUsage);
      expect(runner.runs, isEmpty);
      expect('$err', allOf(contains('lets other machines reach the app'), contains('give --expose too')));
    });
  }

  test('--host 0.0.0.0 --expose gives the host to the runner', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    expect(await devWith(['dev', '--host', '0.0.0.0', '--expose', '--port', '9000'], runner), exitOk);
    expect(runner.environments.single, {'PORT': '9000', 'HOST': '0.0.0.0'});
    expect(runner.runs.single.$2, allOf(contains('bindServer(host, port)'), contains('Exposed (--expose)')));
  });

  test('--host gives the host in place of HOST', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    expect(await devWith(['dev', '--host', 'localhost'], runner, environment: {'HOST': '0.0.0.0'}), exitOk);
    expect(runner.environments.single, {'HOST': 'localhost'});
  });

  for (final arguments in [
    ['dev', '--clock-speed'],
    ['dev', '--clock-speed', 'fast'],
    ['dev', '--clock-speed', '0'],
    ['dev', '--clock-speed=-2'],
    ['dev', '--clock-speed', '2', '--clock-speed', '3'],
    ['dev', '--port', 'x'],
    ['dev', '--port', '70000'],
    ['dev', '--port'],
    ['dev', '--host'],
    ['dev', '--host', 'a', '--host', 'b'],
    ['mock', '--expose'],
    ['routes', '--clock-speed', '2'],
  ]) {
    test('${arguments.join(' ')} gives 64', () async {
      await File('${dir.path}/cadence.yaml').writeAsString(shop);
      final code = await runCli(
        arguments,
        directory: dir,
        out: StringBuffer(),
        err: StringBuffer(),
        runner: FakeAppRunner(const Pass(<String, Object?>{})),
      );
      expect(code, exitUsage);
    });
  }

  test(
    'runs the outbox relay of an app with an outbox and no jobs',
    tags: 'e2e',
    () async {
      final service = shopDirectory.absolute;
      final appFile = File('${service.path}/.dart_tool/cadence_test/dev_outbox_app.dart');
      final script = File('${service.path}/.dart_tool/cadence/dev_outbox_test.dart');
      await appFile.create(recursive: true);
      await appFile.writeAsString(_outboxApp);
      final config = CadenceConfig(
        app: FunctionRef(appFile.absolute.uri, 'buildOutboxApp'),
        tooling: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'toolingRoot'),
        dev: FunctionRef(appFile.absolute.uri, 'outboxRoot'),
      );
      await script.parent.create(recursive: true);
      await script.writeAsString(devRunnerSource(config, devRoot: config.dev!));
      final port = await _freePort();
      final out = StringBuffer();
      final server = DevServer(script, service, dart: Platform.resolvedExecutable, out: out, err: out, port: port);
      final running = server.run();
      try {
        await _until(
          () => '$out'.contains('Listening on'),
          limit: const Duration(minutes: 3),
          what: 'No start',
          out: out,
        );
        expect('$out', contains('Outbox relay: batch 50'));
        final client = HttpClient();
        final request = await client.postUrl(Uri.parse('http://localhost:$port/ping'));
        final response = await request.close();
        await response.drain<void>();
        client.close();
        expect(response.statusCode, 204);
        await _until(
          () => '$out'.contains('delivered prd_ping'),
          limit: const Duration(seconds: 30),
          what: 'No delivery',
          out: out,
        );
      } finally {
        server.stop();
        await running;
        if (appFile.existsSync()) await appFile.delete();
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'with --clock-speed 60, a job of each minute runs about one time in each second',
    tags: 'e2e',
    () async {
      final service = shopDirectory.absolute;
      // The app is in a hidden folder of the shop. Thus `dart analyze` and `dart format` of the repository do not see
      // it while the test runs.
      final appFile = File('${service.path}/.dart_tool/cadence_test/dev_jobs_app.dart');
      final script = await _writeJobsRunner(service, appFile);
      final port = await _freePort();
      final out = StringBuffer();
      final server = DevServer(script, service, dart: Platform.resolvedExecutable, out: out, err: out, port: port);
      final running = server.run();
      try {
        // The compile of the runner is slow on a busy machine. Thus the test waits for the start of the server first,
        // and then gives the ticks their own time.
        await _until(
          () => '$out'.contains('Clock: 60 seconds pass'),
          limit: const Duration(minutes: 3),
          what: 'No start',
          out: out,
        );
        await _until(
          () => 'tick '.allMatches('$out').length >= 3,
          limit: const Duration(seconds: 60),
          what: 'Fewer than 3 ticks',
          out: out,
        );
        expect('$out', allOf(contains('Clock: 60 seconds pass in each second'), contains('Jobs: ')));
        await _expectTickInExplorer(port);
      } finally {
        server.stop();
        await running;
        if (appFile.existsSync()) await appFile.delete();
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  for (final run in [1, 2, 3]) {
    test(
      'a runner that does not compile stops cadence dev with its exit code, and no error escapes (run $run)',
      tags: 'e2e',
      () async {
        final script = File('${dir.path}/broken.dart');
        await script.writeAsString('void main() { this is not dart }');
        final escaped = <Object>[];
        final code = await runZonedGuarded(
          () =>
              DevServer(script, dir, dart: Platform.resolvedExecutable, out: StringBuffer(), err: StringBuffer()).run(),
          (error, _) => escaped.add(error),
        );
        // Wait for the connection to the VM service, which can fail after the runner stops.
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(code, isNot(0));
        expect(escaped, isEmpty);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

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
    expect(
      source,
      allOf(
        contains("import 'package:cadence_auth/cadence_auth.dart' as cadence_auth;"),
        contains("audience: 'cadence-dev', seed: _localSeed()"),
        contains(jsonEncode(localIssuerFile(dir).absolute.path)),
        contains('auth: (root) => auth_library.localAuthenticator(root, _issuer)'),
      ),
    );
    expect(source, isNot(contains('$seed')), reason: 'the source of the runner does not hold the seed');
  });

  test('--auth local with no auth.local gives 78', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    await File('${dir.path}/cadence.yaml').writeAsString(shop.substring(0, shop.indexOf('  local:')));
    expect(
      await runCli(const ['dev', '--auth=local'], directory: dir, out: StringBuffer(), err: err, runner: runner),
      exitConfig,
    );
    expect(err.toString(), contains('cadence.required at /auth/local'));
  });

  test('--auth with another value gives 64', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    expect(
      await runCli(const ['dev', '--auth', 'oidc'], directory: dir, out: StringBuffer(), err: err, runner: runner),
      exitUsage,
    );
  });

  group('the example shop with the dev root', tags: 'e2e', () {
    final service = shopDirectory.absolute;
    // The analysis of `task check` does not read a folder with a name that starts with a dot. `cadence dev` watches it.
    final appFile = File('${service.path}/lib/.cadence_test/cadence_dev_test_app.dart');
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
    }) async => (await appFile.create(recursive: true)).writeAsString('''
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

    // Writes the app function with [body], and waits for [line]. Gives the output after the change.
    Future<String> change(String body, String line) async {
      final mark = out.length;
      await writeApp(body);
      await until(line, from: mark);
      return out.toString().substring(mark);
    }

    Future<(int, String, HttpHeaders)> get(String path) async {
      final request = await client.get('localhost', port, path);
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      return (response.statusCode, body, response.headers);
    }

    Future<Map<String, Object?>> getJson(String path) async => jsonDecode((await get(path)).$2) as Map<String, Object?>;

    // Sends a request that fails, and expects a link to its trace and a record of it. Gives the record and the count.
    Future<(Map<String, Object?>, int)> expectRecordedFailure() async {
      final mark = out.length;
      expect(await status('GET', '/products/prd_missing'), 404);
      await until('GET /products/prd_missing 404: http://localhost:$port/_cadence/traces/', from: mark);
      final requests = (await getJson('/_cadence/api/requests'))['requests']! as List<Object?>;
      final summary = requests.first! as Map<String, Object?>;
      expect((summary['endpoint'], summary['status']), ('GetProduct', 404));
      expect((await getJson('/_cadence/api/traces/${summary['requestId']}'))['status'], 404);
      return (summary, requests.length);
    }

    Future<void> expectExplorerPage(String path) async {
      final (code, page, headers) = await get(path);
      expect(code, 200, reason: path);
      expect(page, contains('cadence explorer'), reason: path);
      expect(headers.contentType?.mimeType, 'text/html', reason: path);
      expect(headers.value('content-security-policy'), isNotNull, reason: path);
    }

    Future<void> expectExplorerApi() async {
      final (script, _, scriptHeaders) = await get('/_cadence/explorer.js');
      expect((script, scriptHeaders.contentType?.mimeType), (200, 'text/javascript'));
      expect((await get('/_cadence/explorer.css')).$1, 200);
      expect((await get('/_cadence/api/routes')).$2, contains('"endpoint":"GetProduct"'));
      expect((await getJson('/_cadence/api/contracts')).keys, contains('GetProduct'));
      expect((await getJson('/_cadence/api/jobs')).keys, containsAll(['jobs', 'runs']));
      expect((await getJson('/_cadence/api/outbox')).keys, ['entries']);
    }

    // cadence explain and cadence trace use the explorer of the dev server.
    Future<void> expectCliUsesExplorer(String id) async {
      final url = 'http://localhost:$port';
      final text = StringBuffer();
      expect(await runCli(['explain', 'GET', '/products/prd_1', '--url', url], out: text, err: text), exitOk);
      expect('$text', allOf(contains('The request gets to the handler.'), contains('204 at handle · GetProduct')));
      text.clear();
      expect(await runCli(['explain', 'GET', '/products/prd_1?include=x', '--url', url], out: text, err: text), 1);
      expect('$text', contains('A step stops the request before the handler.'));
      text.clear();
      expect(await runCli(['trace', id, '--url', url], out: text, err: text), exitOk);
      expect('$text', allOf(contains('404 at '), contains('request $id')));
      expect((await get('/_cadence/explain')).$1, 200);
    }

    setUp(() async {
      await writeApp(builds);
      final config = CadenceConfig(
        app: FunctionRef(Uri.parse('package:shop_service/.cadence_test/cadence_dev_test_app.dart'), 'buildDevTestApp'),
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
      if (appFile.parent.existsSync()) await appFile.parent.delete(recursive: true);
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
        await change('$builds // A change.', 'cadence dev: reloaded.');
        const failed = "=> Fail(Issues.single(const Required(), hint: const Because('a test failure')));";
        expect(
          await change(failed, 'the app did not build, so the old app continues to serve'),
          contains('  - cadence.required: a test failure'),
        );
        expect(await status('GET', '/products/prd_1'), 200);
        // The body has no ');'.
        const broken = '=> buildShopApp(root, auth: auth, security: security';
        expect(
          await change(broken, 'the code does not compile, so the old app continues to serve'),
          contains('cadence_dev_test_app.dart'),
        );
        expect(await status('GET', '/products/prd_1'), 200);
        await change(builds, 'cadence dev: reloaded.');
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
        // The two lines can come in two parts of the output, so wait for the second line.
        await until('Explorer: http://localhost:$port/_cadence');
        final (summary, recorded) = await expectRecordedFailure();
        final id = '${summary['requestId']}';
        for (final path in ['/_cadence', '/_cadence/', '/_cadence/traces/$id', ..._explorerViews]) {
          await expectExplorerPage(path);
        }
        await expectExplorerApi();
        await expectCliUsesExplorer(id);
        // The explorer does not record its own requests.
        expect((await getJson('/_cadence/api/requests'))['requests'], hasLength(recorded));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  test(
    'with --auth local, the example shop accepts a token of cadence token',
    tags: 'e2e',
    () async {
      final service = shopDirectory.absolute;
      expect(await localIssuerSeed(service), isA<Pass<List<int>>>());
      final script = await _writeLocalAuthRunner(service);
      final port = await _freePort();
      final out = StringBuffer();
      final server = DevServer(script, service, dart: Platform.resolvedExecutable, out: out, err: out, port: port);
      final running = server.run();
      final client = HttpClient();
      Future<int> create({String? token}) => _createProduct(client, port, token: token);
      try {
        await _until(
          () => '$out'.contains('Listening on'),
          limit: const Duration(minutes: 1),
          what: 'The server did not start',
          out: out,
        );
        expect(out.toString(), contains('Local issuer: http://localhost:8787, audience cadence-dev.'));
        expect(await create(), 401);
        // The caller is a publisher, so the request gets to the body, and the empty body gives 400.
        expect(await create(token: await _tokenFor(service, 'usr_publisher')), 422);
        // The token is correct, but the subject is not a staff user.
        expect(await create(token: await _tokenFor(service, 'usr_nobody')), 403);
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

  test(
    'with no auth.dev, the dev runner answers 401 for a route that requires authentication',
    tags: 'e2e',
    () async {
      final service = shopDirectory.absolute;
      final script = await _writeAnonymousRunner(
        service,
        'dev_anonymous_test.dart',
        (config) => devRunnerSource(config, devRoot: config.dev!),
      );
      await _serving(service, script, (port, out) async {
        final client = HttpClient();
        try {
          expect(await _createProduct(client, port), 401);
          expect(await _createProduct(client, port, token: 'local-publisher'), 401);
          final response = await (await client.get('localhost', port, '/products/prd_1')).close();
          await response.drain<void>();
          expect(response.statusCode, 200);
        } finally {
          client.close(force: true);
        }
        expect('$out', contains('cadence.yaml has no auth.dev, so each caller is anonymous.'));
      });
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'with no auth.dev, the mock runner answers 401 for a route that requires authentication',
    tags: 'e2e',
    () async {
      final service = shopDirectory.absolute;
      final script = await _writeAnonymousRunner(service, 'mock_anonymous_test.dart', mockRunnerSource);
      await _serving(service, script, (port, _) async {
        final client = HttpClient();
        try {
          expect(await _createProduct(client, port, token: 'local-publisher'), 401);
        } finally {
          client.close(force: true);
        }
      });
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'the mock runner serves an async app function',
    tags: 'e2e',
    () async {
      final service = shopDirectory.absolute;
      // The app is in a hidden folder of the shop. Thus `dart analyze` of the repository does not see it.
      final appFile = File('${service.path}/.dart_tool/cadence_test/mock_async_app.dart');
      await appFile.create(recursive: true);
      await appFile.writeAsString('''
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_service/build_shop_app.dart';
import 'package:shop_service/shop_service.dart';

Future<Checked<App<ShopRoot, ShopDeps>>> buildAsyncShopApp(
  ShopRoot root, {
  required Authenticator<ShopDeps> auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
}) async => buildShopApp(root, auth: auth, security: security);
''');
      final config = CadenceConfig(
        app: FunctionRef(appFile.absolute.uri, 'buildAsyncShopApp'),
        tooling: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'toolingRoot'),
      );
      final script = File('${service.path}/.dart_tool/cadence/mock_async_test.dart');
      await script.parent.create(recursive: true);
      await script.writeAsString(mockRunnerSource(config));
      try {
        await _serving(service, script, (port, _) async {
          final client = HttpClient();
          try {
            final response = await (await client.get('localhost', port, '/products/prd_1')).close();
            await response.drain<void>();
            expect(response.statusCode, 200);
          } finally {
            client.close(force: true);
          }
        });
      } finally {
        if (appFile.existsSync()) await appFile.delete();
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'with HOST 0.0.0.0, the network address of the machine reaches the app, but not the explorer',
    tags: 'e2e',
    () async {
      final address = await _networkAddress();
      if (address == null) {
        markTestSkipped('This machine has no network address.');
        return;
      }
      final service = shopDirectory.absolute;
      final config = (await loadCadenceConfig(directory: service)).valueOrNull!;
      final script = File('${service.path}/.dart_tool/cadence/dev_host_test.dart');
      await script.parent.create(recursive: true);
      await script.writeAsString(devRunnerSource(config, devRoot: config.dev!));
      await _serving(service, script, environment: {'HOST': '0.0.0.0'}, (port, out) async {
        await _until(
          () => '$out'.contains('Exposed (--expose)'),
          limit: const Duration(seconds: 30),
          what: 'The server did not warn',
          out: out,
        );
        final client = HttpClient();
        try {
          expect(await _statusAt(client, address, port, '/products/prd_1'), 200);
          expect(await _statusAt(client, address, port, '/_cadence/api/routes'), 403);
          expect(await _statusAt(client, 'localhost', port, '/_cadence/api/routes'), 200);
        } finally {
          client.close(force: true);
        }
      });
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'the dev runner serves the sockets of the app, and opens them again after a reload',
    tags: 'e2e',
    () async {
      final service = Directory('../../examples/showcase/showcase_service').absolute;
      // The analysis of `task check` does not read a folder with a name that starts with a dot.
      final appFile = File('${service.path}/lib/.cadence_test/cadence_dev_socket_app.dart');
      final script = File('${service.path}/.dart_tool/cadence/dev_socket_test.dart');
      final library = Uri.parse('package:showcase_service/.cadence_test/cadence_dev_socket_app.dart');
      final config = CadenceConfig(
        app: FunctionRef(library, 'buildDevSocketApp'),
        tooling: FunctionRef(library, 'devSocketRoot'),
        dev: FunctionRef(library, 'devSocketRoot'),
      );
      await (await appFile.create(recursive: true)).writeAsString(_socketApp('first'));
      await script.parent.create(recursive: true);
      await script.writeAsString(devRunnerSource(config, devRoot: config.dev!));
      try {
        await _serving(service, script, (port, out) async {
          final (first, firstAnswers) = await _chat(port, 'hello');
          final mark = out.length;
          await appFile.writeAsString(_socketApp('second'));
          await _until(
            () => '$out'.substring(mark).contains('cadence dev: reloaded.'),
            limit: const Duration(minutes: 1),
            what: 'The server did not reload',
            out: out,
          );
          // The reload closes each socket of the old app.
          expect(await firstAnswers.moveNext().timeout(const Duration(seconds: 10)), isFalse);
          expect(first.closeCode, WebSocketStatus.goingAway);
          final (second, _) = await _chat(port, 'again');
          await second.close();
        });
      } finally {
        if (appFile.parent.existsSync()) await appFile.parent.delete(recursive: true);
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  // The mock server watches the example shop, as the dev server does. The tests above write files in the shop. Thus
  // the group is in this file: the test files run at the same time, but the tests of one file do not. The tests do not
  // change a file, so they use one server.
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

    setUpAll(() async {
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
      await until('Listening on');
    });

    tearDownAll(() async {
      client.close(force: true);
      server.stop();
      await running;
    });

    test('serves a documented response', () async {
      final (status, body, _) = await send('GET', '/products/prd_1');
      expect(status, 200);
      expect((body! as Map<String, Object?>).keys, containsAll(['id', 'name', 'price']));
    });

    test('Prefer chooses an other status', () async {
      final (missing, problem, _) = await send('GET', '/products/prd_1', headers: {'prefer': 'code=404'});
      expect((missing, (problem! as Map<String, Object?>)['status']), (404, 404));
    });

    test('a wrong request gets 422', () async {
      final publisher = {'authorization': 'Bearer local-publisher', 'idempotency-key': 'key-1'};
      final (invalid, _, _) = await send('POST', '/products', headers: publisher, body: <String, Object?>{});
      expect(invalid, 422);
    });

    test('a preflight from the allowed origin may send Prefer', () async {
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
    });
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

/// An app of the shop with no jobs. `POST /ping` records an outbox effect that is not eager. Only a relay delivers it.
const _outboxApp = r'''
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';

Future<Checked<ShopRoot>> outboxRoot({Clock clock = const Clock.system()}) => localRoot();

const _ping = Endpoint<Object?>.post(
  '/ping',
  name: 'Ping',
  incoming: RequestContract<Object?>(name: 'IncomingPing', read: _readNothing),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a test'),
  responses: {204: ResponseSpec.empty()},
);

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

Checked<App<ShopRoot, ShopDeps>> buildOutboxApp(
  ShopRoot root, {
  required Authenticator<ShopDeps> auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
}) => App.build<ShopRoot, ShopDeps>(
  routes: [
    Route<Object?, ShopDeps>.handle(_ping, (_, ctx, _) async {
      ctx.effects.record(const ProductCreated(productId: 'prd_ping', sku: 'PING', name: 'Ping', status: .draft));
      return const Reply.noContent();
    }),
  ],
  root: root,
  work: shopWork,
  unbound: ShopDeps.unbound,
  effects: EffectHandling(
    registry: EffectRegistry<ShopDeps>([
      EffectRoute.outbox<ProductCreated, ShopDeps>(
        ProductCreated.contract,
        handle: (event, ctx, deps) async {
          print('delivered ${event.productId}');
          return Checked.ok;
        },
      ),
    ]),
    outbox: (deps) => deps.outbox,
  ),
  authenticator: auth,
  security: security,
);
''';
