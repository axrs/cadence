part of 'app_runner.dart';

/// The function of `auth.local`, and the file that holds the seed of the local issuer.
typedef DevLocalAuth = ({FunctionRef authenticator, File seedFile});

/// Gives the source of the runner of `cadence dev` for the [config] and its [devRoot].
///
/// The runner calls the dev root, and builds the app with these arguments:
///
/// - `auth`: the authenticator of `auth.dev`, from the dev root. If the configuration has no `auth.dev`, an
///   authenticator that makes each caller anonymous.
/// - `security`: `SecurityPolicy.relaxed(environment: Environment.local)`.
///
/// Then the runner writes the route listing, and serves the app on `127.0.0.1`, also for `localhost`. The port is
/// the environment variable `PORT`, or 8080. If the app has jobs, the runner also runs them with `JobWorkers`. The
/// service extension [rebuildExtension] builds the app again after a hot reload. Then the new app serves the next requests, and new
/// workers run its jobs. The package of the service must have `cadence_shelf` as a dependency or as a dev dependency.
///
/// If [clockSpeed] is not `null`, the runner makes a clock where [clockSpeed] seconds pass in each second. The
/// runner calls the dev root as `devRoot(clock: clock)`, and the workers use the same clock. If the dev root has no
/// `clock` parameter, the app does not build.
///
/// If [localAuth] is not `null`, the runner reads the seed from its file when it starts, and makes the
/// `LocalIssuer` with it. The source of the runner does not hold the seed. The runner gives the dev root and
/// the issuer to the function of `auth.local`, and uses the result in place of the authenticator of `auth.dev`. The
/// package of the service must then have `cadence_auth`.
///
/// If the app does not build at the start, the runner writes each issue, and stops with 78. If the port does not
/// open, the runner stops with 1.
String devRunnerSource(CadenceConfig config, {required FunctionRef devRoot, num? clockSpeed, DevLocalAuth? localAuth}) {
  return _filled(_devRunnerText, {
    ..._devAppValues(config, devRoot, localAuth?.authenticator),
    ..._devIssuerValues(localAuth),
    ..._devClockValues(devRoot, clockSpeed),
    ..._explorerValues(),
  });
}

/// Gives the [text] with the value of each placeholder `{{name}}` of the [values], in the sequence of the values.
String _filled(String text, Map<String, String> values) =>
    values.entries.fold(text, (filled, entry) => filled.replaceAll('{{${entry.key}}}', entry.value));

/// Gives the values of the libraries, the names and the authenticator of the dev runner.
///
/// The [local] function of `auth.local` takes the place of the function of `auth.dev`.
Map<String, String> _devAppValues(CadenceConfig config, FunctionRef dev, FunctionRef? local) {
  final auth = local ?? config.devAuth;
  return {
    'appLibrary': '${config.app.library}',
    'devLibrary': '${dev.library}',
    'authKitImport': local == null ? '' : "import 'package:cadence_auth/cadence_auth.dart' as cadence_auth;\n",
    'authImport': auth == null ? '' : "import '${auth.library}' as auth_library;\n",
    'appName': config.app.name,
    'authArgument': switch ((local, auth)) {
      (final local?, _) => ', auth: (root) => auth_library.${local.name}(root, _issuer)',
      (null, final auth?) => ', auth: auth_library.${auth.name}',
      (null, null) => '',
    },
    'rebuildExtension': rebuildExtension,
    'namespaceRecordPath': namespaceRecordPath,
    'dev': '$dev',
    'app': '${config.app}',
  };
}

/// Gives the values of the local issuer of the dev runner. With no [local] authentication, the runner has no issuer.
Map<String, String> _devIssuerValues(DevLocalAuth? local) => {
  'issuer': local == null
      ? ''
      : _filled(_devIssuerText, {
          'localIssuerUrl': localIssuerUrl,
          'localAudience': localAudience,
          'path': _dartString(local.seedFile.absolute.path),
        }),
  'issuerLine': local == null
      ? ''
      : "\n  stdout.writeln('Local issuer: $localIssuerUrl, audience $localAudience. "
            "Run cadence token --sub <id> for a token.');",
};

/// Gives the values of the clock of the dev runner. With a [clockSpeed], the clock is faster than the system clock.
Map<String, String> _devClockValues(FunctionRef dev, num? clockSpeed) => clockSpeed == null
    ? {
        'clockSpeed': 'const Clock _clock = Clock.system();',
        'clockLine': '',
        'maxSleepLine': '',
        'makeRoot': 'root_library.${dev.name}()',
        'speedClock': '',
      }
    : {
        'clockSpeed': 'final Clock _clock = _SpeedClock($clockSpeed);',
        'clockLine':
            "\n  stdout.writeln('Clock: $clockSpeed seconds pass in each second, from \${_clock.now().toIso8601String()}.');",
        // The scheduler waits for one minute of the clock at most.
        'maxSleepLine': '\n    maxSleep: Duration(microseconds: (60000000 / $clockSpeed).round()),',
        'makeRoot': 'Function.apply(root_library.${dev.name}, const [], {#clock: _clock})',
        'speedClock': _devSpeedClockText,
      };

/// Gives the page, the script and the style of the explorer, in base64.
Map<String, String> _explorerValues() => {
  'explorerHtml': base64Encode(utf8.encode(explorerHtml)),
  'explorerScript': base64Encode(utf8.encode(explorerScript)),
  'explorerStyle': base64Encode(utf8.encode(explorerStyle)),
};

/// The text of [devRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _devIssuerText = '''

final _issuer = cadence_auth.LocalIssuer(issuer: '{{localIssuerUrl}}', audience: '{{localAudience}}', seed: _localSeed());

/// Reads the seed of the local issuer from the file that cadence dev wrote. This source does not hold the seed.
List<int> _localSeed() {
  try {
    final data = jsonDecode(File({{path}}).readAsStringSync());
    if (data case {'seed': final String text}) return base64Url.decode(text);
    stderr.writeln('The file of the local issuer has no seed.');
  } on Object catch (error) {
    stderr.writeln('The runner did not read the key of the local issuer: \$error');
  }
  exit(1);
}
''';

/// The text of [devRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _devSpeedClockText = '''

final class _SpeedClock implements Clock {
  _SpeedClock(this.speed);

  final num speed;
  final DateTime _start = DateTime.now().toUtc();
  final Stopwatch _watch = Stopwatch()..start();

  @override
  DateTime now() => _start.add(Duration(microseconds: (_watch.elapsedMicroseconds * speed).round()));
}
''';
