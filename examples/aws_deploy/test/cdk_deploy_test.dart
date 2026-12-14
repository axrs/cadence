// A deploy test on real AWS. It runs only if CADENCE_AWS_DEPLOY is 1 and CADENCE_CDK_NODE_MODULES names a folder
// `node_modules` with `aws-cdk-lib`, `constructs`, `typescript`, `@types/node` and `aws-cdk`, with the credentials
// and the region of AWS in the environment. The account must have the bootstrap of CDK in the region. The test
// deploys the app with the CDK construct of `cadence infra export`, checks each part, and destroys the stack.
@Tags(['deploy'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/deploy_support.dart';

/// The folder `node_modules` of CDK.
final _modules = environment['CADENCE_CDK_NODE_MODULES'];

/// The CDK app: one stack with the construct, the tags of the run on each resource, and the endpoints as outputs.
///
/// The name of the stack is the prefix of each name that CloudFormation makes. Thus the policy of the test user
/// covers the functions, the roles and the log groups.
const _appTs = r'''
import { App, CfnOutput, Stack, Tags } from 'aws-cdk-lib';
import * as lambda from 'aws-cdk-lib/aws-lambda';
import { CadenceInfra } from './infra/cadence_infra';
const app = new App();
const stack = new Stack(app, 'Deploy', { stackName: process.env.CADENCE_DEPLOY_NAME });
const infra = new CadenceInfra(stack, 'Cadence', {
  code: lambda.Code.fromAsset('function.zip'),
  exportFile: 'infra/cadence.infra.json',
  name: process.env.CADENCE_DEPLOY_NAME,
});
Tags.of(stack).add('project', 'cadence');
Tags.of(stack).add('run', process.env.CADENCE_DEPLOY_RUN!);
new CfnOutput(stack, 'ApiEndpoint', { value: infra.api.apiEndpoint });
new CfnOutput(stack, 'ChatEndpoint', { value: `${infra.sockets['Chat'].apiEndpoint}/live` });
''';

/// The options of the TypeScript compiler for the CDK app.
const _tsconfig = {
  'compilerOptions': {
    'target': 'ES2022',
    'module': 'commonjs',
    'strict': true,
    'outDir': 'out',
    'rootDir': '.',
    'skipLibCheck': true,
    'types': ['node'],
  },
};

void main() {
  group(
    'the CDK construct of cadence infra export on AWS',
    skip: deploySkip(['CADENCE_CDK_NODE_MODULES']),
    timeout: const Timeout(Duration(minutes: 40)),
    () {
      final package = Directory.current.path;
      late Directory root;
      late Link link;
      late Uri api;
      late String socketUrl;
      var deployed = false;
      final run = 'run-${DateTime.now().millisecondsSinceEpoch}';
      final cdkEnvironment = {'CADENCE_DEPLOY_NAME': deployName, 'CADENCE_DEPLOY_RUN': run};

      Future<String> cdk(List<String> arguments) async {
        final result = await Process.run(
          'node',
          ['node_modules/aws-cdk/bin/cdk', ...arguments, '--app', 'node out/app.js'],
          workingDirectory: root.path,
          environment: cdkEnvironment,
          runInShell: Platform.isWindows,
        );
        if (result.exitCode != 0) fail('cdk ${arguments.join(' ')} gave ${result.exitCode}:\n${result.stderr}');
        return '${result.stdout}';
      }

      setUpAll(() async {
        root = await Directory.systemTemp.createTemp('cadence_cdk_deploy_');
        link = Link('${root.path}/node_modules');
        await link.create(_modules!);
        await compileBootstrap(package, '${root.path}/bootstrap');
        await writeBootstrapZip(await File('${root.path}/bootstrap').readAsBytes(), '${root.path}/function.zip');
        await exportInfra(package, root.path, ['--format', 'cdk', '--name', deployName]);
        await File('${root.path}/app.ts').writeAsString(_appTs);
        await File('${root.path}/tsconfig.json').writeAsString(jsonEncode(_tsconfig));
        await runOk('node', ['node_modules/typescript/bin/tsc', '-p', '.'], root.path);
        deployed = true;
        await cdk(['deploy', '--require-approval', 'never', '--outputs-file', 'outputs.json', '--no-color']);
        final outputs = jsonDecode(await File('${root.path}/outputs.json').readAsString()) as Map<String, Object?>;
        final stack = outputs[deployName]! as Map<String, Object?>;
        api = Uri.parse('${stack['ApiEndpoint']}');
        socketUrl = '${stack['ChatEndpoint']}';
      });

      tearDownAll(() async {
        if (deployed) await cdk(['destroy', '--force', '--no-color']);
        await deleteLogGroups();
        await expectNothingLeft();
        // Delete the link first. Then the recursive delete of the folder cannot go into the shared modules.
        await link.delete();
        await root.delete(recursive: true);
      });

      test('the tags of the stack are on each resource', () async {
        final found = await tagged(run);
        for (final kind in [':function:$deployName-', ':table/$deployName-', ':$deployName-standard']) {
          expect(found, contains(contains(kind)), reason: 'a resource with $kind has the tag run');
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
