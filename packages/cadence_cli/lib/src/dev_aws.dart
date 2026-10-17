/// The AWS Emulator container of `cadence dev --with aws`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'dev_container.dart';

/// The AWS Emulator in a container, for `cadence dev --with aws`.
///
/// The [AWS Emulator](https://docs.aws.amazon.com/emulator/) is a local emulator of the AWS APIs from AWS. One
/// endpoint serves DynamoDB, S3, SQS and the other services. The state is in memory only. AWS publishes no image, so
/// build the image [image] from the Dockerfile of [guide] before you use `--with aws`.
///
/// The container has the label `cadence.dev=aws`, and the runtime removes it when it stops.
final class DevAws implements DevService {
  DevAws._(this.runtime, this.id, this.port, this.folder, this._accessKeyId, this._secretAccessKey);

  /// The name of the image. Build it with `docker build -t aws-emulator .` from the Dockerfile of [guide].
  static const image = 'aws-emulator';

  /// The guide with the Dockerfile of the image.
  static const guide = 'https://docs.aws.amazon.com/emulator/latest/userguide/getting-started-docker.html';

  /// The region of each request. The emulator has one account and one region.
  static const region = 'us-east-1';

  /// The port of the emulator in the container.
  static const containerPort = 9297;

  /// The container runtime: `docker` or `podman`.
  final String runtime;

  /// The id of the container.
  final String id;

  /// The port of the emulator on `127.0.0.1`.
  final int port;

  /// The folder of the certificate authority of the emulator. [stop] deletes it.
  final Directory folder;

  final String _accessKeyId;
  final String _secretAccessKey;

  /// The HTTPS endpoint of each service. Use the address `127.0.0.1`, not `localhost`: then the S3 clients put the
  /// bucket in the path.
  Uri get endpoint => Uri.parse('https://127.0.0.1:$port');

  /// The PEM file of the certificate authority of the emulator.
  String get caBundle => '${folder.path}${Platform.pathSeparator}ca.pem';

  @override
  String get title => 'the AWS Emulator';

  @override
  String get description => 'the AWS Emulator is at $endpoint (AWS_ENDPOINT_URL, AWS_CA_BUNDLE).';

  /// The variables of the AWS SDKs. `DynamoDbClient.fromEnvironment` and `S3Client.fromEnvironment` of
  /// `cadence_aws` read them.
  @override
  Map<String, String> get environment => {
    'AWS_ENDPOINT_URL': '$endpoint',
    'AWS_ACCESS_KEY_ID': _accessKeyId,
    'AWS_SECRET_ACCESS_KEY': _secretAccessKey,
    'AWS_REGION': region,
    'AWS_DEFAULT_REGION': region,
    'AWS_CA_BUNDLE': caBundle,
    'AWS_EC2_METADATA_DISABLED': 'true',
  };

  /// Starts a container with the first runtime of [runtimes] that this machine has, and waits until the emulator is
  /// healthy.
  ///
  /// The emulator makes new credentials and a new certificate authority at each start. This method reads them from
  /// the container. If no runtime is available, the image is missing, or the emulator is not healthy in [timeout],
  /// the result is a `Fail` with `Unavailable` and the reason. Then the container is removed. This method does not
  /// throw.
  static Future<Checked<DevAws>> start({
    List<String> runtimes = const ['docker', 'podman'],
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final runtime = await containerRuntime(runtimes);
    if (runtime == null) return unavailable('--with aws needs a container runtime. Install Docker or Podman.');
    if ((await runContainerTool(runtime, ['image', 'inspect', image]))?.exitCode != 0) {
      return unavailable('--with aws needs the image $image. Build it from the Dockerfile of $guide');
    }
    final run = await runContainerTool(runtime, [
      'run',
      '--detach',
      '--rm',
      '--label',
      'cadence.dev=aws',
      '--memory=2g',
      '--memory-swap=2g',
      '--publish',
      '127.0.0.1::$containerPort',
      image,
      '-p',
      '$containerPort',
      '-t',
      'off',
    ]);
    if (run == null || run.exitCode != 0) {
      return unavailable('$runtime did not start $image: ${run?.stderr ?? 'no output'}'.trim());
    }
    final id = (run.stdout as String).trim();
    final port = await publishedPort(runtime, id, containerPort);
    final ready = port == null ? null : await _ready(runtime, id, port, timeout);
    if (ready == null) {
      await runContainerTool(runtime, ['rm', '--force', id]);
      return unavailable('the AWS Emulator in the container $id was not ready in ${timeout.inSeconds} seconds');
    }
    return Pass(ready);
  }

  @override
  Future<void> stop() async {
    await runContainerTool(runtime, ['rm', '--force', id]);
    try {
      await folder.delete(recursive: true);
    } on FileSystemException {
      // The folder is temporary. If the delete fails, the system removes it later.
    }
  }

  /// Reads the credentials and the certificate authority from the container, and waits for `/__admin/health`.
  static Future<DevAws?> _ready(String runtime, String id, int port, Duration timeout) async {
    const files = '/home/emulator/.aws/emulator/$containerPort';
    final until = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(until)) {
      final credentials = await runContainerTool(runtime, ['exec', id, 'cat', '$files/emulator_credentials']);
      final ca = await runContainerTool(runtime, ['exec', id, 'cat', '$files/ca.pem']);
      if (credentials?.exitCode == 0 && ca?.exitCode == 0) {
        final values = _values(credentials!.stdout as String);
        final key = values['aws_access_key_id'];
        final secret = values['aws_secret_access_key'];
        final pem = ca!.stdout as String;
        if (key != null && secret != null && await _healthy(port, pem)) {
          final folder = await Directory.systemTemp.createTemp('cadence_aws_');
          await File('${folder.path}${Platform.pathSeparator}ca.pem').writeAsString(pem);
          return DevAws._(runtime, id, port, folder, key, secret);
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return null;
  }

  static Map<String, String> _values(String text) => {
    for (final line in const LineSplitter().convert(text))
      if (line.split('=') case [final key, final value]) key.trim(): value.trim(),
  };

  static Future<bool> _healthy(int port, String pem) async {
    final http = HttpClient(context: SecurityContext()..setTrustedCertificatesBytes(utf8.encode(pem)));
    try {
      final request = await http.getUrl(Uri.parse('https://127.0.0.1:$port/__admin/health'));
      final response = await request.close();
      return response.statusCode == 200 && (await utf8.decodeStream(response)).trim() == 'ok';
    } on Object {
      return false;
    } finally {
      http.close(force: true);
    }
  }

  @override
  String toString() => 'DevAws($runtime, $id, $endpoint)';
}
