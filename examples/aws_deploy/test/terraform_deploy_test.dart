// A deploy test on real AWS. It runs only if CADENCE_AWS_DEPLOY is 1 and CADENCE_TERRAFORM names the program
// `terraform`, with the credentials and the region of AWS in the environment. It deploys the app with the Terraform
// template of `cadence infra export`, checks each part, and destroys each resource at the end.
@Tags(['deploy'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/deploy_support.dart';

/// The program `terraform`.
final _terraform = environment['CADENCE_TERRAFORM'] ?? 'terraform';

/// The root module: the module of the export, with the zip of `cadence build lambda` and the tag `run`.
///
/// The roles get the permissions boundary `cadence-deploy-boundary`. Make it in the account from
/// `boundary_policy.json` before the test.
String _mainTf(String run) =>
    '''
provider "aws" {
  region = "$deployRegion"
}

data "aws_caller_identity" "current" {}

module "deploy" {
  source               = "./infra"
  name                 = "$deployName"
  env                  = "test"
  lambda_zip           = "\${path.root}/function.zip"
  permissions_boundary = "arn:aws:iam::\${data.aws_caller_identity.current.account_id}:policy/$deployName-boundary"
  tags                 = { project = "cadence", run = "$run" }
}

output "api_endpoint" {
  value = module.deploy.api_endpoint
}

output "socket_endpoints" {
  value = module.deploy.socket_endpoints
}
''';

void main() {
  group(
    'the Terraform template of cadence infra export on AWS',
    skip: deploySkip(['CADENCE_TERRAFORM']),
    timeout: const Timeout(Duration(minutes: 30)),
    () {
      final package = Directory.current.path;
      late Directory root;
      late Uri api;
      late String socketUrl;
      var applied = false;
      final run = 'run-${DateTime.now().millisecondsSinceEpoch}';

      setUpAll(() async {
        root = await Directory.systemTemp.createTemp('cadence_deploy_');
        await buildFunctionZip(package, '${root.path}/function.zip');
        await exportInfra(package, root.path, ['--format', 'terraform', '--name', deployName]);
        await File('${root.path}/main.tf').writeAsString(_mainTf(run));
        await runOk(_terraform, ['init', '-input=false', '-no-color'], root.path);
        applied = true;
        await runOk(_terraform, ['apply', '-auto-approve', '-input=false', '-no-color'], root.path);
        final outputs = jsonDecode(await runOk(_terraform, ['output', '-json'], root.path)) as Map<String, Object?>;
        api = Uri.parse('${(outputs['api_endpoint']! as Map)['value']}');
        socketUrl = '${((outputs['socket_endpoints']! as Map)['value']! as Map)['Chat']}';
      });

      tearDownAll(() async {
        if (applied) await runOk(_terraform, ['destroy', '-auto-approve', '-input=false', '-no-color'], root.path);
        await deleteLogGroups();
        await expectNothingLeft();
        await root.delete(recursive: true);
      });

      test('the export writes the policy to deploy, and the module tags each resource', () async {
        final policy = File('${root.path}/infra/deploy_policy.json');
        expect(await policy.readAsString(), contains('arn:aws:lambda:*:*:function:$deployName-*'));
        final boundary = File('${root.path}/infra/boundary_policy.json');
        expect(await boundary.readAsString(), contains('arn:aws:sqs:*:*:$deployName-*'));
        final found = await tagged(run);
        for (final end in [
          ':function:$deployName-api',
          ':function:$deployName-jobs',
          ':table/$deployName-connections',
          ':$deployName-standard',
        ]) {
          expect(found, contains(endsWith(end)), reason: 'a resource that ends with $end has the tag run');
        }
      });

      test('the HTTP API gives a route to the function', () => expectHello(api));

      test(
        'the socket answers, and a job from the SQS queue sends to it',
        () => expectSocketAndJob(socketUrl, package),
        timeout: const Timeout(Duration(minutes: 3)),
      );
    },
  );
}
