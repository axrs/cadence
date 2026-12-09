/// The AWS Emulator in a container, for tests.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';

/// The name of the image of the AWS Emulator.
///
/// AWS publishes no image. Build it with `docker build -t aws-emulator .` from the Dockerfile of [awsEmulatorGuide].
const awsEmulatorImage = 'aws-emulator';

/// The guide with the Dockerfile of [awsEmulatorImage].
const awsEmulatorGuide = 'https://docs.aws.amazon.com/emulator/latest/userguide/getting-started-docker.html';

/// The variable that names the folder of an emulator that runs already.
///
/// The emulator writes its endpoint, its credentials and its certificate authority to this folder at each start, for
/// example `~/.aws/emulator/9297`.
const awsEmulatorVariable = 'CADENCE_AWS_EMULATOR';

/// The reason to skip the tests that need the AWS Emulator, or `null` if they can run.
///
/// The tests can run if [awsEmulatorVariable] names a folder, or if a container runtime and [awsEmulatorImage] are on
/// this machine.
final String? awsEmulatorSkip = _skipReason(Platform.environment[awsEmulatorVariable]);

/// The AWS Emulator that the tests share, in a container that the tests start and remove.
///
/// The emulator uses about 700 MiB of memory. Thus all the tests on this machine share one container, with the name
/// [name]. The first [acquire] starts the container. The last [release] removes it. If [awsEmulatorVariable] names a
/// folder, the tests use that emulator, and no container starts.
final class AwsEmulatorContainer {
  AwsEmulatorContainer._(this.environment, this._release);

  /// The name of the shared container.
  static const name = _name;

  /// The port of the emulator in the container.
  static const containerPort = _port;

  /// The region of each request. The emulator has one account and one region.
  static const region = 'us-east-1';

  /// The variables of the AWS SDKs for the emulator.
  ///
  /// The variables are `AWS_ENDPOINT_URL`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_REGION` and
  /// `AWS_CA_BUNDLE`. The `fromEnvironment` constructors of the clients read them.
  final Map<String, String> environment;

  final Future<void> Function() _release;

  /// Gives the emulator, and starts the shared container if no container runs.
  ///
  /// If no runtime is available, or the emulator is not ready in [timeout], the result is a `Fail` with `Unavailable`
  /// and the reason. This method does not throw.
  static Future<Checked<AwsEmulatorContainer>> acquire({Duration timeout = const Duration(minutes: 2)}) async {
    final folder = Platform.environment[awsEmulatorVariable];
    if (folder != null && folder.isNotEmpty) return _running(folder);
    final runtime = _containerRuntime;
    if (runtime == null) return _unavailable('The AWS Emulator needs a container runtime. Install Docker or Podman.');
    return _Shared(runtime).acquire(timeout);
  }

  /// Tells that this user of the emulator stopped.
  ///
  /// If no other user remains, removes the shared container. Call this method one time for each [acquire].
  Future<void> release() => _release();
}

const _name = 'cadence-aws-emulator';
const _port = 9297;

/// The container runtime on this machine: `docker` or `podman`, or `null` if there is none.
final String? _containerRuntime = () {
  for (final runtime in ['docker', 'podman']) {
    if (_runSync(runtime, ['version'])?.exitCode == 0) return runtime;
  }
  return null;
}();

String? _skipReason(String? folder) {
  if (folder != null && folder.isNotEmpty) return null;
  final runtime = _containerRuntime;
  if (runtime == null) return 'These tests start the AWS Emulator in a container. Install Docker or Podman.';
  if (_runSync(runtime, ['image', 'inspect', awsEmulatorImage])?.exitCode == 0) return null;
  return 'These tests need the image $awsEmulatorImage. Build it from the Dockerfile of $awsEmulatorGuide, '
      'or set $awsEmulatorVariable.';
}

/// Gives the emulator that writes its files to [folder]. The release does nothing.
Checked<AwsEmulatorContainer> _running(String folder) {
  final config = _valuesOf(File('$folder/config'));
  final credentials = _valuesOf(File('$folder/emulator_credentials'));
  final endpoint = config['endpoint_url'];
  if (endpoint == null || credentials['aws_access_key_id'] == null) {
    return _unavailable('$awsEmulatorVariable names $folder, but the folder has no endpoint or credentials.');
  }
  return Pass(AwsEmulatorContainer._(_environmentOf(endpoint, credentials, '$folder/ca.pem'), () async {}));
}

/// The shared container of one [runtime], with its lock and its leases in the folder `.cadence/aws_emulator` of the user.
final class _Shared {
  _Shared(this.runtime);

  final String runtime;
  final Directory home = _homeOf(Platform.environment);

  /// A lock that no user holds for longer than this is a lock of a test that stopped.
  static const _staleLock = Duration(minutes: 10);

  /// A lease that is older than this is a lease of a test that stopped.
  static const _staleLease = Duration(hours: 2);

  Directory get _leases => Directory('${home.path}/leases');

  Future<Checked<AwsEmulatorContainer>> acquire(Duration timeout) async {
    final lease = File('${_leases.path}/${pid}_${Random().nextInt(1 << 32)}');
    final id = await _locked(() async {
      await lease.create(recursive: true);
      return await _runningId() ?? await _start();
    });
    final environment = id == null ? null : await _ready(id, _bundleOf(lease), timeout);
    if (environment == null) {
      await _releaseLease(lease);
      return _unavailable('The AWS Emulator in the container $_name was not ready in ${timeout.inSeconds} seconds.');
    }
    return Pass(AwsEmulatorContainer._(environment, () => _releaseLease(lease)));
  }

  /// Deletes the [lease]. If no other lease remains, removes the container and the files of its certificate authority.
  Future<void> _releaseLease(File lease) => _locked(() async {
    await _deleteQuietly(lease);
    await _deleteQuietly(_bundleOf(lease));
    if (_liveLeases().isNotEmpty) return;
    await _tool(runtime, ['rm', '--force', _name]);
    final bundles = home.listSync().whereType<File>().where((file) => file.uri.pathSegments.last.startsWith('ca-'));
    await Future.wait(bundles.map(_deleteQuietly));
  });

  List<File> _liveLeases() {
    final now = DateTime.now();
    final leases = _leases.existsSync() ? _leases.listSync().whereType<File>() : const <File>[];
    return leases.where((lease) => now.difference(_modifiedOf(lease) ?? now) < _staleLease).toList();
  }

  /// Gives the id of the container [AwsEmulatorContainer.name], or `null` if it does not run.
  Future<String?> _runningId() async {
    final ps = await _tool(runtime, ['ps', '--quiet', '--no-trunc', '--filter', 'name=^$_name\$']);
    final id = ps?.exitCode == 0 ? (ps!.stdout as String).trim() : '';
    return id.isEmpty ? null : id;
  }

  /// Starts the container [AwsEmulatorContainer.name], and gives its id, or `null` if the runtime did not start it.
  Future<String?> _start() async {
    final run = await _tool(runtime, _runArguments);
    return run?.exitCode == 0 ? (run!.stdout as String).trim() : null;
  }

  static const _runArguments = [
    'run',
    '--detach',
    '--rm',
    '--name',
    _name,
    '--label',
    'cadence.test=aws-emulator',
    '--memory=2g',
    '--memory-swap=2g',
    '--publish',
    '127.0.0.1::$_port',
    awsEmulatorImage,
    '-p',
    '$_port',
    '-t',
    'off',
  ];

  /// Gives the file of the certificate authority for the [lease].
  ///
  /// Each lease has its own file. If the users shared one file, a client could read it while another user writes it.
  File _bundleOf(File lease) => File('${home.path}/ca-${lease.uri.pathSegments.last}.pem');

  /// Waits until the emulator in the container [id] is healthy, and gives its variables, or `null` after [timeout].
  ///
  /// Writes the certificate authority of the emulator to [bundle].
  Future<Map<String, String>?> _ready(String id, File bundle, Duration timeout) async {
    final until = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(until)) {
      final environment = await _healthyEnvironment(id, bundle);
      if (environment != null) return environment;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return null;
  }

  /// Reads the port, the credentials and the certificate authority of the container [id], and checks the health.
  Future<Map<String, String>?> _healthyEnvironment(String id, File bundle) async {
    final port = await _publishedPort(id);
    final credentials = await _cat(id, 'emulator_credentials');
    final pem = await _cat(id, 'ca.pem');
    if (port == null || credentials == null || pem == null) return null;
    final endpoint = 'https://127.0.0.1:$port';
    if (!await _healthy(endpoint, pem)) return null;
    await bundle.writeAsString(pem);
    return _environmentOf(endpoint, _valuesOfText(credentials), bundle.path);
  }

  Future<int?> _publishedPort(String id) async {
    final port = await _tool(runtime, ['port', id, '$_port/tcp']);
    if (port?.exitCode != 0) return null;
    final address = (port!.stdout as String).trim().split('\n').first;
    return int.tryParse(address.substring(address.lastIndexOf(':') + 1));
  }

  /// Gives the text of the [file] of the emulator in the container [id], or `null` if it is not there.
  Future<String?> _cat(String id, String file) async {
    final cat = await _tool(runtime, ['exec', id, 'cat', '/home/emulator/.aws/emulator/$_port/$file']);
    return cat?.exitCode == 0 ? cat!.stdout as String : null;
  }

  /// Runs [body] while this process holds the lock of [home].
  ///
  /// A file that only one user can make is the lock. It also works between the isolates of one process.
  Future<T> _locked<T>(Future<T> Function() body) async {
    final lock = File('${home.path}/lock');
    await _take(lock);
    try {
      return await body();
    } finally {
      await _deleteQuietly(lock);
    }
  }

  Future<void> _take(File lock) async {
    await home.create(recursive: true);
    while (!await _create(lock)) {
      final modified = _modifiedOf(lock);
      if (modified != null && DateTime.now().difference(modified) > _staleLock) await _deleteQuietly(lock);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

/// Gives the folder of the lock and the leases, in the home folder of the user.
///
/// The folder is not in the temporary folder. Some runs of the tests give each package its own temporary folder, and
/// all the packages must see the same leases.
Directory _homeOf(Map<String, String> environment) {
  final user = environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
  final base = user == null || user.isEmpty ? Directory.systemTemp.path : user;
  return Directory('$base/.cadence/aws_emulator');
}

Future<bool> _create(File file) async {
  try {
    await file.create(exclusive: true);
    return true;
  } on FileSystemException {
    return false;
  }
}

DateTime? _modifiedOf(File file) {
  try {
    return file.lastModifiedSync();
  } on FileSystemException {
    return null;
  }
}

Future<void> _deleteQuietly(File file) async {
  try {
    await file.delete();
  } on FileSystemException {
    // Another user deleted the file first.
  }
}

/// Gets `/__admin/health` of the [endpoint] with the certificate authority [pem]. Gives `true` for `ok`.
Future<bool> _healthy(String endpoint, String pem) async {
  final http = HttpClient(context: SecurityContext()..setTrustedCertificatesBytes(utf8.encode(pem)));
  try {
    final response = await (await http.getUrl(Uri.parse('$endpoint/__admin/health'))).close();
    return response.statusCode == 200 && (await utf8.decodeStream(response)).trim() == 'ok';
  } on Object {
    return false;
  } finally {
    http.close(force: true);
  }
}

Map<String, String> _environmentOf(String endpoint, Map<String, String> credentials, String caBundle) => {
  'AWS_ENDPOINT_URL': endpoint,
  'AWS_ACCESS_KEY_ID': credentials['aws_access_key_id'] ?? '',
  'AWS_SECRET_ACCESS_KEY': credentials['aws_secret_access_key'] ?? '',
  'AWS_REGION': AwsEmulatorContainer.region,
  'AWS_CA_BUNDLE': caBundle,
};

Map<String, String> _valuesOf(File file) => file.existsSync() ? _valuesOfText(file.readAsStringSync()) : const {};

/// Gives the `key = value` lines of an AWS file of configuration.
Map<String, String> _valuesOfText(String text) => Map.fromEntries(
  const LineSplitter()
      .convert(text)
      .map((line) => line.split('='))
      .where((parts) => parts.length == 2)
      .map((parts) => MapEntry(parts.first.trim(), parts.last.trim())),
);

Future<ProcessResult?> _tool(String runtime, List<String> arguments) async {
  try {
    return await Process.run(runtime, arguments);
  } on ProcessException {
    return null;
  }
}

ProcessResult? _runSync(String runtime, List<String> arguments) {
  try {
    return Process.runSync(runtime, arguments);
  } on ProcessException {
    return null;
  }
}

Checked<AwsEmulatorContainer> _unavailable(String reason) =>
    Fail(Issues.single(const Unavailable(), hint: Because(reason)));
