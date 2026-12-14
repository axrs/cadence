// The parts that the deploy tests of the Terraform module and of the CDK construct share.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:test/test.dart';

/// The environment of the test.
final environment = Platform.environment;

/// The prefix of each resource. The policy of the test user gives access only to the resources with this prefix.
const deployName = 'cadence-deploy';

/// The region of the deploy.
final deployRegion = AwsCredentials.regionFromEnvironment(environment: environment).valueOrNull ?? 'ap-southeast-2';

/// Gives a reason to skip the deploy test, or `null` if `CADENCE_AWS_DEPLOY` is 1 and each of [variables] is set.
String? deploySkip(List<String> variables) {
  final missing = [
    if (environment['CADENCE_AWS_DEPLOY'] != '1') 'CADENCE_AWS_DEPLOY=1',
    for (final variable in variables)
      if (environment[variable] == null) variable,
  ];
  return missing.isEmpty ? null : 'set ${missing.join(', ')} and the AWS credentials to deploy on AWS';
}

/// Runs the [executable] in the [directory], and fails the test if the exit code is not 0. Gives the output.
Future<String> runOk(String executable, List<String> arguments, String directory) async {
  final result = await Process.run(executable, arguments, workingDirectory: directory, runInShell: Platform.isWindows);
  if (result.exitCode != 0) {
    fail('$executable ${arguments.join(' ')} gave ${result.exitCode}:\n${result.stdout}${result.stderr}');
  }
  return '${result.stdout}';
}

/// Calls [attempt] until it gives a value, for at most [limit]. A new function or route can need some seconds.
Future<T> eventually<T>(Future<T?> Function() attempt, {Duration limit = const Duration(seconds: 90)}) async {
  final end = DateTime.now().add(limit);
  Object? last;
  while (DateTime.now().isBefore(end)) {
    try {
      if (await attempt() case final value?) return value;
    } on Object catch (error) {
      last = error;
    }
    await Future<void>.delayed(const Duration(seconds: 3));
  }
  fail('No result after $limit. The last error: $last');
}

/// Compiles the bootstrap of the [package] for Linux on arm64 to the [file].
Future<void> compileBootstrap(String package, String file) => runOk(Platform.resolvedExecutable, [
  'compile',
  'exe',
  'bin/bootstrap.dart',
  '-o',
  file,
  '--target-os',
  'linux',
  '--target-arch',
  'arm64',
], package);

/// Runs `cadence infra export` in the [package] with the [arguments], and moves the files to the folder `infra` of
/// the [root].
Future<void> exportInfra(String package, String root, List<String> arguments) async {
  await runOk(Platform.resolvedExecutable, ['run', 'cadence_cli:cadence', 'infra', 'export', ...arguments], package);
  final infra = Directory('$root/infra')..createSync();
  for (final file in Directory('$package/infra').listSync().whereType<File>()) {
    file.copySync('${infra.path}/${file.uri.pathSegments.last}');
  }
  Directory('$package/infra').deleteSync(recursive: true);
}

/// Writes a zip with one file, `bootstrap`, with the [bytes] and the mode 0755.
///
/// A zip that a tool makes on Windows has no mode for the program. Then Lambda cannot run the bootstrap.
Future<void> writeBootstrapZip(List<int> bytes, String file) async {
  final name = utf8.encode('bootstrap');
  final crc = _crc32(bytes);
  final local = BytesBuilder()
    ..add(_le32(0x04034b50))
    ..add(_le16(20))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le32(0))
    ..add(_le32(crc))
    ..add(_le32(bytes.length))
    ..add(_le32(bytes.length))
    ..add(_le16(name.length))
    ..add(_le16(0))
    ..add(name);
  final central = BytesBuilder()
    ..add(_le32(0x02014b50))
    ..add(_le16(0x031e))
    ..add(_le16(20))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le32(0))
    ..add(_le32(crc))
    ..add(_le32(bytes.length))
    ..add(_le32(bytes.length))
    ..add(_le16(name.length))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le32(0x81ed << 16))
    ..add(_le32(0))
    ..add(name);
  final offset = local.length + bytes.length;
  final end = BytesBuilder()
    ..add(_le32(0x06054b50))
    ..add(_le16(0))
    ..add(_le16(0))
    ..add(_le16(1))
    ..add(_le16(1))
    ..add(_le32(central.length))
    ..add(_le32(offset))
    ..add(_le16(0));
  await File(file).writeAsBytes([...local.takeBytes(), ...bytes, ...central.takeBytes(), ...end.takeBytes()]);
}

List<int> _le16(int value) => [value & 0xff, (value >> 8) & 0xff];

List<int> _le32(int value) => [value & 0xff, (value >> 8) & 0xff, (value >> 16) & 0xff, (value >> 24) & 0xff];

int _crc32(List<int> bytes) {
  var crc = 0xffffffff;
  for (final byte in bytes) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  return crc ^ 0xffffffff;
}

/// An AWS API with the JSON protocol: the name for SigV4, the start of the host, the prefix of the header
/// `x-amz-target`, and the version of the protocol.
typedef AwsJsonApi = ({String service, String host, String target, String version});

const _logs = (service: 'logs', host: 'logs', target: 'Logs_20140328', version: '1.1');

const _tagging = (service: 'tagging', host: 'tagging', target: 'ResourceGroupsTaggingAPI_20170126', version: '1.1');

const _dynamo = (service: 'dynamodb', host: 'dynamodb', target: 'DynamoDB_20120810', version: '1.0');

const _sqs = (service: 'sqs', host: 'sqs', target: 'AmazonSQS', version: '1.0');

/// Calls the [operation] of the [api], and gives the output.
Future<Map<String, Object?>> awsCall(AwsJsonApi api, String operation, Map<String, Object?> input) async {
  final keys = AwsCredentials.fromEnvironment(environment: environment).valueOrNull!;
  final signer = SigV4(keys, region: deployRegion, service: api.service);
  final url = Uri.parse('https://${api.host}.$deployRegion.amazonaws.com/');
  final http = HttpClient();
  try {
    final body = utf8.encode(jsonEncode(input));
    final headers = {
      'content-type': 'application/x-amz-json-${api.version}',
      'x-amz-target': '${api.target}.$operation',
    };
    final signed = signer.signHeaders(method: 'POST', url: url, at: DateTime.now(), headers: headers, body: body);
    final request = await http.postUrl(url);
    ({...headers, ...signed}).forEach((key, value) => request.headers.set(key, value, preserveHeaderCase: true));
    request.add(body);
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    if (response.statusCode != 200) fail('$operation gave ${response.statusCode}: $text');
    return text.isEmpty ? {} : jsonDecode(text) as Map<String, Object?>;
  } finally {
    http.close(force: true);
  }
}

/// Deletes the log groups that Lambda made for the functions. Terraform and CloudFormation do not know them.
Future<void> deleteLogGroups() async {
  const prefix = {'logGroupNamePrefix': '/aws/lambda/$deployName-'};
  final listed = await awsCall(_logs, 'DescribeLogGroups', prefix);
  for (final group in (listed['logGroups'] as List<Object?>?) ?? const []) {
    await awsCall(_logs, 'DeleteLogGroup', {'logGroupName': (group! as Map)['logGroupName']});
  }
  final left = await awsCall(_logs, 'DescribeLogGroups', prefix);
  expect(left['logGroups'], isEmpty, reason: 'the teardown must delete each log group');
}

/// Checks that no DynamoDB table and no SQS queue with the prefix [deployName] is left after the teardown.
Future<void> expectNothingLeft() async {
  final tables = await awsCall(_dynamo, 'ListTables', {});
  final left = [
    for (final table in tables['TableNames']! as List)
      if ('$table'.startsWith('$deployName-')) table,
  ];
  expect(left, isEmpty, reason: 'the teardown must delete each table');
  final queues = await awsCall(_sqs, 'ListQueues', {'QueueNamePrefix': '$deployName-'});
  expect(queues['QueueUrls'] ?? const <Object?>[], isEmpty, reason: 'the teardown must delete each queue');
}

/// Gives the ARNs of the resources with the tag `run` of this [run].
Future<List<String>> tagged(String run) async {
  final found = await awsCall(_tagging, 'GetResources', {
    'TagFilters': [
      {
        'Key': 'run',
        'Values': [run],
      },
    ],
  });
  return [for (final item in found['ResourceTagMappingList']! as List) '${(item as Map)['ResourceARN']}'];
}

/// Checks that `GET /hello` of the HTTP [api] gives the line of the function.
Future<void> expectHello(Uri api) async {
  final http = HttpClient();
  addTearDown(() => http.close(force: true));
  final answer = await eventually(() async {
    final response = await (await http.getUrl(api.resolve('/hello'))).close();
    final text = await utf8.decodeStream(response);
    return response.statusCode == 200 ? text : null;
  });
  expect(jsonDecode(answer), {'text': 'hello from lambda'});
}

/// Checks that the socket at [socketUrl] answers a line, and that the job `Broadcast` from SQS sends to it.
///
/// The command `cadence job enqueue` of the [package] puts the job in the queue `cadence-deploy-standard`.
Future<void> expectSocketAndJob(String socketUrl, String package) async {
  final socket = await eventually(() => WebSocket.connect(socketUrl));
  addTearDown(socket.close);
  final received = StreamIterator<Object?>(socket);
  socket.add(jsonEncode({'text': 'ping'}));
  expect(await received.moveNext().timeout(const Duration(seconds: 30)), isTrue);
  final answer = '${(jsonDecode('${received.current}') as Map)['text']}';
  expect(answer, endsWith(' ping'));
  final connection = answer.substring(0, answer.length - ' ping'.length);
  await runOk(Platform.resolvedExecutable, [
    'run',
    'cadence_cli:cadence',
    'job',
    'enqueue',
    'Broadcast',
    '--input',
    jsonEncode({'connection': connection, 'text': 'from a job'}),
    '--env',
    'deploy',
  ], package);
  expect(await received.moveNext().timeout(const Duration(seconds: 90)), isTrue);
  expect(jsonDecode('${received.current}'), {'text': 'from a job'});
}
