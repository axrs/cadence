// A deploy test on real AWS. It runs only if CADENCE_AWS_DEPLOY is 1 and CADENCE_TERRAFORM names the program
// `terraform`, with the credentials and the region of AWS in the environment. It deploys the app with the Terraform
// template of `cadence infra export`, checks each part, and destroys each resource at the end.
@Tags(['deploy'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:test/test.dart';

final _environment = Platform.environment;

/// The program `terraform`.
final _terraform = _environment['CADENCE_TERRAFORM'];

final String? _skip = _environment['CADENCE_AWS_DEPLOY'] == '1' && _terraform != null
    ? null
    : 'set CADENCE_AWS_DEPLOY=1, CADENCE_TERRAFORM and the AWS credentials to deploy on AWS';

/// The name of the Terraform module, and the prefix of each resource.
const _name = 'cadence-deploy';

/// The root module: the zip of the bootstrap with the mode 0755, and the module of the export with the tag `run`.
String _mainTf(String region, String run) =>
    '''
provider "aws" {
  region = "$region"
}

data "archive_file" "code" {
  type             = "zip"
  source_file      = "\${path.root}/bootstrap"
  output_path      = "\${path.root}/function.zip"
  output_file_mode = "0755"
}

module "deploy" {
  source     = "./infra"
  name       = "$_name"
  lambda_zip = data.archive_file.code.output_path
  tags       = { project = "cadence", run = "$run" }
}

output "api_endpoint" {
  value = module.deploy.api_endpoint
}

output "socket_endpoints" {
  value = module.deploy.socket_endpoints
}
''';

/// Runs the [executable] in the [directory], and fails the test if the exit code is not 0. Gives the output.
Future<String> _run(String executable, List<String> arguments, String directory) async {
  final result = await Process.run(executable, arguments, workingDirectory: directory, runInShell: Platform.isWindows);
  if (result.exitCode != 0) {
    fail('$executable ${arguments.join(' ')} gave ${result.exitCode}:\n${result.stdout}${result.stderr}');
  }
  return '${result.stdout}';
}

/// Calls [attempt] until it gives a value, for at most [limit]. A new function or route can need some seconds.
Future<T> _eventually<T>(Future<T?> Function() attempt, {Duration limit = const Duration(seconds: 90)}) async {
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

/// Calls the [operation] of an AWS API with the JSON 1.1 protocol, and gives the output.
///
/// The [api] gives the name for SigV4, the start of the host, and the prefix of the header `x-amz-target`.
Future<Map<String, Object?>> _awsCall(
  ({String service, String host, String target}) api,
  String operation,
  Map<String, Object?> input,
) async {
  final region = AwsCredentials.regionFromEnvironment(environment: _environment).valueOrNull ?? 'ap-southeast-2';
  final keys = AwsCredentials.fromEnvironment(environment: _environment).valueOrNull!;
  final signer = SigV4(keys, region: region, service: api.service);
  final url = Uri.parse('https://${api.host}.$region.amazonaws.com/');
  final http = HttpClient();
  try {
    final body = utf8.encode(jsonEncode(input));
    final headers = {'content-type': 'application/x-amz-json-1.1', 'x-amz-target': '${api.target}.$operation'};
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

const _logs = (service: 'logs', host: 'logs', target: 'Logs_20140328');

const _tagging = (service: 'tagging', host: 'tagging', target: 'ResourceGroupsTaggingAPI_20170126');

/// Deletes the log groups that Lambda made for the functions. Terraform does not know them.
Future<void> _deleteLogGroups() async {
  const prefix = {'logGroupNamePrefix': '/aws/lambda/$_name-'};
  final listed = await _awsCall(_logs, 'DescribeLogGroups', prefix);
  for (final group in (listed['logGroups'] as List<Object?>?) ?? const []) {
    await _awsCall(_logs, 'DeleteLogGroup', {'logGroupName': (group! as Map)['logGroupName']});
  }
  final left = await _awsCall(_logs, 'DescribeLogGroups', prefix);
  expect(left['logGroups'], isEmpty, reason: 'the teardown must delete each log group');
}

/// Gives the ARNs of the resources with the tag `run` of this [run].
Future<List<String>> _tagged(String run) async {
  final found = await _awsCall(_tagging, 'GetResources', {
    'TagFilters': [
      {
        'Key': 'run',
        'Values': [run],
      },
    ],
  });
  return [for (final item in found['ResourceTagMappingList']! as List) '${(item as Map)['ResourceARN']}'];
}

void main() {
  group(
    'the Terraform template of cadence infra export on AWS',
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 30)),
    () {
      final package = Directory.current.path;
      final region = AwsCredentials.regionFromEnvironment(environment: _environment).valueOrNull ?? 'ap-southeast-2';
      late Directory root;
      late Uri api;
      late String socketUrl;
      var applied = false;
      final run = 'run-${DateTime.now().millisecondsSinceEpoch}';

      setUpAll(() async {
        root = await Directory.systemTemp.createTemp('cadence_deploy_');
        await _run(Platform.resolvedExecutable, [
          'compile',
          'exe',
          'bin/bootstrap.dart',
          '-o',
          '${root.path}/bootstrap',
          '--target-os',
          'linux',
          '--target-arch',
          'arm64',
        ], package);
        await _run(Platform.resolvedExecutable, [
          'run',
          'cadence_cli:cadence',
          'infra',
          'export',
          '--format',
          'terraform',
          '--name',
          _name,
        ], package);
        final infra = Directory('${root.path}/infra')..createSync();
        for (final file in Directory('$package/infra').listSync().whereType<File>()) {
          file.copySync('${infra.path}/${file.uri.pathSegments.last}');
        }
        Directory('$package/infra').deleteSync(recursive: true);
        await File('${root.path}/main.tf').writeAsString(_mainTf(region, run));
        await _run(_terraform!, ['init', '-input=false', '-no-color'], root.path);
        applied = true;
        await _run(_terraform!, ['apply', '-auto-approve', '-input=false', '-no-color'], root.path);
        final outputs = jsonDecode(await _run(_terraform!, ['output', '-json'], root.path)) as Map<String, Object?>;
        api = Uri.parse('${(outputs['api_endpoint']! as Map)['value']}');
        socketUrl = '${((outputs['socket_endpoints']! as Map)['value']! as Map)['Chat']}';
      });

      tearDownAll(() async {
        if (applied) await _run(_terraform!, ['destroy', '-auto-approve', '-input=false', '-no-color'], root.path);
        await _deleteLogGroups();
        await root.delete(recursive: true);
      });

      test('the export writes the policy to deploy, and the module tags each resource', () async {
        final policy = File('${root.path}/infra/deploy_policy.json');
        expect(await policy.readAsString(), contains('arn:aws:lambda:*:*:function:$_name-*'));
        final tagged = await _tagged(run);
        for (final end in [
          ':function:$_name-api',
          ':function:$_name-jobs',
          ':table/$_name-connections',
          ':$_name-standard',
        ]) {
          expect(tagged, contains(endsWith(end)), reason: 'a resource that ends with $end has the tag run');
        }
      });

      test('the HTTP API gives a route to the function', () async {
        final http = HttpClient();
        addTearDown(() => http.close(force: true));
        final answer = await _eventually(() async {
          final response = await (await http.getUrl(api.resolve('/hello'))).close();
          final text = await utf8.decodeStream(response);
          return response.statusCode == 200 ? text : null;
        });
        expect(jsonDecode(answer), {'text': 'hello from lambda'});
      });

      test('the socket answers, and a job from the SQS queue sends to it', () async {
        final socket = await _eventually(() => WebSocket.connect(socketUrl));
        addTearDown(socket.close);
        final received = StreamIterator<Object?>(socket);
        socket.add(jsonEncode({'text': 'ping'}));
        expect(await received.moveNext().timeout(const Duration(seconds: 30)), isTrue);
        final answer = '${(jsonDecode('${received.current}') as Map)['text']}';
        expect(answer, endsWith(' ping'));
        final connection = answer.substring(0, answer.length - ' ping'.length);
        await _run(Platform.resolvedExecutable, [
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
      }, timeout: const Timeout(Duration(minutes: 3)));
    },
  );
}
