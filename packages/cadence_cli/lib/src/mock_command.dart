/// The command `cadence mock`.
library;

import 'dart:io';

import 'app_runner.dart';
import 'cadence_config.dart';

/// Runs `cadence mock` for the [config] of the service in [directory], and gives the exit code.
///
/// The command serves a mock of the app on `localhost`, with `mockApp` of `cadence_test`. Each handler gives a
/// documented response of its endpoint. A request still goes through its contract, so a wrong request gets `422`. The
/// mock uses the tooling root, so it does no I/O, and the authenticator of `auth.dev` if the configuration has one.
///
/// The port is [port], or the environment variable `PORT`, or 8080. The same [seed] gives the same samples. If you
/// give [cors], a browser on this origin can call the mock, and can send the header `Prefer`.
///
/// The server runs until you press Ctrl+C. If the app or its mock does not build, the exit code is 78. If the port
/// does not open, the exit code is 1. The package of the service must have `cadence_shelf` and `cadence_test`. This
/// method does not throw.
Future<int> mock(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  int? port,
  int seed = 0,
  String? cors,
}) => runner.serve(
  directory,
  'mock',
  mockRunnerSource(config, seed: seed, cors: cors),
  environment: {if (port != null) 'PORT': '$port'},
);

/// Gives the source of the runner of `cadence mock` for the [config].
///
/// The runner calls the tooling root, and builds the app with the authenticator of `auth.dev` and
/// `SecurityPolicy.relaxed(environment: Environment.local)`. If you give [cors], the policy allows this origin, and
/// the header `Prefer` in a request. Then `mockApp` replaces each handler, with the [seed]. The runner writes the
/// route listing, and serves the mock on `127.0.0.1`, also for `localhost`. The port is the environment variable
/// `PORT`, or 8080.
String mockRunnerSource(CadenceConfig config, {int seed = 0, String? cors}) {
  final auth = config.devAuth;
  final corsArgument = cors == null
      ? ''
      : ", cors: Cors.allow(origins: {'${cors.replaceAll("'", '')}'}, allowHeaders: {...Cors.defaultAllowHeaders, 'prefer'})";
  return _mockRunnerSourceText
      .replaceAll('{{appLibrary}}', '${config.app.library}')
      .replaceAll('{{toolingLibrary}}', '${config.tooling.library}')
      .replaceAll('{{authImport}}', auth == null ? '' : "import '${auth.library}' as auth_library;\n")
      .replaceAll('{{appName}}', config.app.name)
      .replaceAll('{{authArgument}}', auth == null ? '' : ', auth: auth_library.${auth.name}')
      .replaceAll('{{seed}}', '$seed')
      .replaceAll('{{toolingName}}', config.tooling.name)
      .replaceAll('{{tooling}}', '${config.tooling}')
      .replaceAll('{{app}}', '${config.app}')
      .replaceAll('{{corsArgument}}', corsArgument);
}

/// The text of [mockRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _mockRunnerSourceText = '''
// The `cadence` command wrote this file. Do not change it. The command writes it again for each run.
import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cadence_test/cadence_test.dart' show mockApp;
import '{{appLibrary}}' as app_library;
import '{{toolingLibrary}}' as root_library;
{{authImport}}
// The static types of the functions give the type arguments R and D.
Future<void> main() => _serve(app_library.{{appName}}{{authArgument}});

Future<void> _serve<R, D>(
  FutureOr<Checked<App<R, D>>> Function(R root, {required Authenticator<D> auth, required SecurityPolicy security})
  build, {
  Authenticator<D> Function(R root)? auth,
}) async {
  final App<R, D> app;
  switch (await _build(build, auth)) {
    case Fail(:final issues):
      stderr.writeln('The mock did not build. Issues: \${issues.length}.');
      for (final issue in issues) {
        stderr.writeln('  - \${issue.describe()}');
      }
      exit(78);
    case Pass(:final value):
      app = value;
  }
  stdout
    ..writeln(app.describe())
    ..writeln();
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;
  final HttpServer server;
  try {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    // The `SecurityPolicy` of the app gives the security headers, not `dart:io`.
    server.defaultResponseHeaders.clear();
  } on Object catch (error) {
    stderr.writeln('The mock did not open localhost:\$port: \$error');
    exit(1);
  }
  final handler = toShelf(app);
  server.listen((request) => handleHttpRequest(handler, request));
  stdout
    ..writeln('Each handler gives a documented response, with the seed {{seed}}.')
    ..writeln('Choose a response with the header Prefer: code=<status> or Prefer: example=<name>.')
    ..writeln('Listening on http://localhost:\${server.port}');
}

Future<Checked<App<R, D>>> _build<R, D>(
  FutureOr<Checked<App<R, D>>> Function(R root, {required Authenticator<D> auth, required SecurityPolicy security})
  build,
  Authenticator<D> Function(R root)? auth,
) async {
  try {
    final Object? made = await root_library.{{toolingName}}();
    var root = made;
    if (made is Checked<Object?>) {
      switch (made) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          root = value;
      }
    }
    if (root is! R) {
      stderr.writeln('{{tooling}} gave \${root.runtimeType}, not the root of {{app}}.');
      return Fail(Issues.single(Unexpected(root.runtimeType, StackTrace.current)));
    }
    const security = SecurityPolicy.relaxed(environment: Environment.local{{corsArgument}});
    final authenticator = auth?.call(root) ?? _Anonymous<D>();
    return switch (await build(root, auth: authenticator, security: security)) {
      Fail(:final issues) => Fail(issues),
      Pass(value: final app) => mockApp(app, seed: {{seed}}),
    };
  } on Object catch (error, stackTrace) {
    stderr.writeln('cadence mock could not build the app with {{app}} and {{tooling}}: \$error');
    return Fail(Issues.single(Unexpected(error, stackTrace)));
  }
}

/// The authenticator of an app with no `auth.dev`. It makes each caller [Anonymous], so a route that requires
/// authentication gives 401.
///
/// Do not use `NoAuthenticator` here. `App.build` refuses a route that requires authentication with it.
final class _Anonymous<D> implements Authenticator<D> {
  const _Anonymous();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D deps) async => const Anonymous();
}
''';
