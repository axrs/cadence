import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'infra_command_test.dart' show infraResult;
import 'support/fake_app_runner.dart';

/// The `terraform` executable. If it is not set, the Terraform checks are skipped. `TF_PLUGIN_CACHE_DIR` can keep
/// the AWS provider between runs.
final terraform = Platform.environment['CADENCE_TERRAFORM'];

/// A `node_modules` folder with `aws-cdk-lib`, `constructs`, `typescript` and `@types/node`. If it is not set, the
/// CDK checks are skipped.
final cdkModules = Platform.environment['CADENCE_CDK_NODE_MODULES'];

const _yaml = 'lambda:\n  functions:\n    public: [GetProduct]\n    api: "*"\n';

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_infra_');
    await File('${dir.path}/cadence.yaml').writeAsString('$shop\n$_yaml');
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> export(String format, {Map<String, Object?>? result}) => runCli(
    ['infra', 'export', '--format', format],
    directory: dir,
    out: out,
    err: err,
    runner: FakeAppRunner(Pass(result ?? infraResult)),
  );

  Future<ProcessResult> run(String executable, List<String> arguments, String directory) =>
      Process.run(executable, arguments, workingDirectory: directory, runInShell: Platform.isWindows);

  test('writes the JSON and the template to infra', () async {
    expect(await export('cdk'), exitOk);
    expect(await export('terraform'), exitOk);
    final infra = '${dir.path}/infra';
    expect(jsonDecode(await File('$infra/cadence.infra.json').readAsString()), contains('functions'));
    expect(await File('$infra/cadence_infra.ts').readAsString(), startsWith('// The `cadence infra export` command'));
    expect(await File('$infra/cadence_infra.tf').readAsString(), startsWith('# The `cadence infra export` command'));
  });

  test('each template gives each function the secrets and the parameters, and the permission to read them', () async {
    expect(await export('cdk'), exitOk);
    expect(await export('terraform'), exitOk);
    final cdkTemplate = await File('${dir.path}/infra/cadence_infra.ts').readAsString();
    final terraformTemplate = await File('${dir.path}/infra/cadence_infra.tf').readAsString();
    expect(
      cdkTemplate,
      allOf(
        contains('readonly secrets?: Record<string, secretsmanager.ISecret>;'),
        contains('readonly parameters?: Record<string, string>;'),
        contains('secret.grantRead(fn)'),
        contains("'ssm:GetParametersByPath'"),
      ),
    );
    expect(
      RegExp('grantConfig\\(').allMatches(cdkTemplate),
      hasLength(2),
      reason: 'the jobs function and each HTTP function',
    );
    expect(
      terraformTemplate,
      allOf(
        contains('variable "secrets"'),
        contains('variable "parameters"'),
        contains('variable "kms_key_arns"'),
        contains('"secretsmanager:GetSecretValue"'),
        contains('"ssm:GetParametersByPath"'),
      ),
    );
    expect(RegExp('merge\\(var.environment, local.config,').allMatches(terraformTemplate), hasLength(2));
  });

  test('with --out, json writes the file and not the standard output', () async {
    final code = await runCli(
      ['infra', 'export', '--format', 'json', '--out', '${dir.path}/deploy'],
      directory: dir,
      out: out,
      err: err,
      runner: FakeAppRunner(Pass(infraResult)),
    );
    expect(code, exitOk);
    expect(File('${dir.path}/deploy/cadence.infra.json').existsSync(), isTrue);
    expect(File('${dir.path}/deploy/cadence_infra.ts').existsSync(), isFalse);
  });

  test('a template refuses a schedule that EventBridge Scheduler cannot express', () async {
    final jobs = [
      {
        'name': 'Odd',
        'queue': 'reports',
        'timeoutSeconds': 60,
        'maxAttempts': 3,
        'schedule': {'every': 90, 'zone': 'UTC'},
      },
    ];
    expect(await export('terraform', result: {...infraResult, 'jobs': jobs}), exitProblem);
    expect(err.toString(), contains('cannot express the schedules of these jobs: Odd'));
    expect(await export('json', result: {...infraResult, 'jobs': jobs}), exitOk);
  });

  test('refuses an unknown format and an empty --out', () async {
    expect(await export('pulumi'), exitUsage);
    expect(
      await runCli(['infra', 'export', '--format', 'cdk', '--out', ''], directory: dir, out: out, err: err),
      exitUsage,
    );
  });

  test(
    'the Terraform module is valid, and plans each resource',
    skip: terraform == null ? 'set CADENCE_TERRAFORM to run' : null,
    () async {
      expect(await export('terraform'), exitOk);
      final root = dir.path;
      await File('$root/bootstrap').writeAsString('x');
      await File('$root/function.zip').writeAsBytes(const [
        0x50,
        0x4b,
        0x05,
        0x06,
        ...[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
      ]);
      await File('$root/main.tf').writeAsString('''
provider "aws" {
  region                      = "ap-southeast-2"
  access_key                  = "AKIDPLAN"
  secret_key                  = "plan"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}
module "shop" {
  source        = "./infra"
  name          = "shop"
  lambda_zip    = "\${path.root}/function.zip"
  authorizer_id = "abc123"
  secrets       = { DATABASE_SECRET = "arn:aws:secretsmanager:ap-southeast-2:111122223333:secret:shop/db-AbCdEf" }
  parameters    = { SHOP_PARAMETERS = "/shop/prod/" }
}
''');
      final init = await run(terraform!, ['init', '-backend=false', '-input=false', '-no-color'], root);
      expect(init.exitCode, 0, reason: '${init.stdout}${init.stderr}');
      final format = await run(terraform!, ['fmt', '-check', '-recursive'], root);
      expect(format.exitCode, 0, reason: '${format.stdout}');
      final validate = await run(terraform!, ['validate', '-no-color'], root);
      expect(validate.exitCode, 0, reason: '${validate.stdout}${validate.stderr}');
      final plan = await run(terraform!, ['plan', '-refresh=false', '-input=false', '-no-color'], root);
      expect(plan.exitCode, 0, reason: '${plan.stdout}${plan.stderr}');
      expect(plan.stdout, contains('Plan: 22 to add'));
      // The variables of a function include the queue URLs, so plan shows them only after apply. The policy is known.
      expect(plan.stdout, contains('"secretsmanager:GetSecretValue"'));
      expect(plan.stdout, contains('arn:aws:ssm:ap-southeast-2:*:parameter/shop/prod/*'));
      expect(plan.stdout, contains('cron(0 3 * * ? *)'));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'the CDK construct compiles, and synthesizes each resource',
    skip: cdkModules == null ? 'set CADENCE_CDK_NODE_MODULES to run' : null,
    () async {
      expect(await export('cdk'), exitOk);
      final root = dir.path;
      final modules = cdkModules!;
      final link = Link('$root/node_modules');
      await link.create(modules);
      // Delete the link first. Then the recursive delete of the folder cannot go into the shared modules.
      addTearDown(() => link.delete());
      await Directory('$root/code').create();
      await File('$root/code/bootstrap').writeAsString('x');
      await File('$root/app.ts').writeAsString('''
import { App, Stack } from 'aws-cdk-lib';
import * as lambda from 'aws-cdk-lib/aws-lambda';
import { HttpJwtAuthorizer } from 'aws-cdk-lib/aws-apigatewayv2-authorizers';
import * as secretsmanager from 'aws-cdk-lib/aws-secretsmanager';
import { CadenceInfra } from './infra/cadence_infra';
const app = new App({ outdir: 'cdk.out' });
const stack = new Stack(app, 'Shop');
const authorizer = new HttpJwtAuthorizer('Jwt', 'https://issuer.example.com', { jwtAudience: ['shop'] });
new CadenceInfra(stack, 'Cadence', {
  code: lambda.Code.fromAsset('code'),
  authorizer,
  exportFile: 'infra/cadence.infra.json',
  secrets: {
    DATABASE_SECRET: secretsmanager.Secret.fromSecretCompleteArn(
      stack, 'Database', 'arn:aws:secretsmanager:ap-southeast-2:111122223333:secret:shop/db-AbCdEf'),
  },
  parameters: { SHOP_PARAMETERS: '/shop/prod/' },
});
app.synth();
''');
      await File('$root/tsconfig.json').writeAsString(
        jsonEncode({
          'compilerOptions': {
            'target': 'ES2022',
            'module': 'commonjs',
            'strict': true,
            'outDir': 'out',
            'rootDir': '.',
            'skipLibCheck': true,
            'types': ['node'],
          },
          'files': ['app.ts', 'infra/cadence_infra.ts'],
        }),
      );
      final compile = await run('node', ['node_modules/typescript/bin/tsc', '-p', '.'], root);
      expect(compile.exitCode, 0, reason: '${compile.stdout}${compile.stderr}');
      final synth = await run('node', ['out/app.js'], root);
      expect(synth.exitCode, 0, reason: '${synth.stdout}${synth.stderr}');
      final template =
          jsonDecode(await File('$root/cdk.out/Shop.template.json').readAsString()) as Map<String, Object?>;
      final resources = (template['Resources']! as Map<String, Object?>).values.cast<Map<String, Object?>>();
      List<Map<String, Object?>> of(String type) => [
        for (final resource in resources)
          if (resource['Type'] == type) resource['Properties']! as Map<String, Object?>,
      ];
      expect(of('AWS::Lambda::Function'), hasLength(3));
      for (final function in of('AWS::Lambda::Function')) {
        final variables = (function['Environment']! as Map)['Variables']! as Map;
        expect(variables['SHOP_PARAMETERS'], '/shop/prod/');
        expect(variables, contains('DATABASE_SECRET'));
      }
      final policies = jsonEncode(of('AWS::IAM::Policy'));
      expect(policies, allOf(contains('secretsmanager:GetSecretValue'), contains('ssm:GetParametersByPath')));
      expect(policies, contains(':parameter/shop/prod/*'));
      expect(
        {for (final route in of('AWS::ApiGatewayV2::Route')) route['RouteKey']: route['AuthorizationType']},
        {'GET /products/{productId}': 'NONE', 'POST /products': 'JWT', 'GET /products/export': 'JWT'},
      );
      expect(of('AWS::Scheduler::Schedule').single['ScheduleExpression'], 'cron(0 3 * * ? *)');
      expect(of('AWS::SQS::Queue'), hasLength(2));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
