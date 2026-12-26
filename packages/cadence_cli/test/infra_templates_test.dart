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

/// The routes of the shop, a chat socket in the function `api`, and the queue of the outbox. The name of that queue
/// has a `.`, which SQS does not accept.
final _withSocket = {
  ...infraResult,
  'queues': [
    ...infraResult['queues']!,
    {'name': 'cadence.outbox', 'concurrency': 1},
  ],
  'routes': [
    ...infraResult['routes']!,
    {
      'endpoint': 'Chat',
      'method': 'GET',
      'path': '/chat/{room}',
      'routeKey': 'GET /chat/{room}',
      'authentication': 'required',
      'scopes': <Object?>[],
      'streams': false,
      'rateLimits': <Object?>[],
      'socket': true,
    },
  ],
};

/// The root module of Terraform that uses the module of the export, with fake credentials for a plan.
const _mainTf = r'''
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
  env           = "prod"
  suffix        = "dev"
  lambda_zip    = "${path.root}/function.zip"
  authorizer_id = "abc123"
  secrets       = { DATABASE_SECRET = "arn:aws:secretsmanager:ap-southeast-2:111122223333:secret:shop/db-AbCdEf" }
  parameters    = { SHOP_PARAMETERS = "/shop/prod/" }
  tags          = { project = "shop", owner = "team-a" }

  disable_execute_api_endpoint = true
  socket_callback_urls         = { Chat = "https://live.example.com" }
}
''';

/// The CDK app that uses the construct of the export, with a secret and the parameters.
const _appTs = r'''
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
  env: 'prod',
  name: 'shop',
  suffix: 'dev',
  secrets: {
    DATABASE_SECRET: secretsmanager.Secret.fromSecretCompleteArn(
      stack, 'Database', 'arn:aws:secretsmanager:ap-southeast-2:111122223333:secret:shop/db-AbCdEf'),
  },
  parameters: { SHOP_PARAMETERS: '/shop/prod/' },
  disableExecuteApiEndpoint: true,
  socketCallbackUrls: { Chat: 'https://live.example.com' },
});
app.synth();
''';

/// The bytes of an empty ZIP file.
const _emptyZip = [0x50, 0x4b, 0x05, 0x06, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];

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
  'files': ['app.ts', 'infra/cadence_infra.ts'],
};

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
    runner: FakeAppRunner(Pass(result ?? _withSocket)),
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

  test('with terraform, writes the policy to deploy the module, for the resources of --name', () async {
    final code = await runCli(
      ['infra', 'export', '--format', 'terraform', '--name', 'shop-prod'],
      directory: dir,
      out: out,
      err: err,
      runner: FakeAppRunner(Pass(_withSocket)),
    );
    expect(code, exitOk);
    final policy =
        jsonDecode(await File('${dir.path}/infra/deploy_policy.json').readAsString()) as Map<String, Object?>;
    final resources = [for (final statement in policy['Statement']! as List) (statement as Map)['Resource']];
    expect(
      resources,
      containsAll(['arn:aws:lambda:*:*:function:shop-prod-*', 'arn:aws:dynamodb:*:*:table/shop-prod-*']),
    );
    final boundary = await File('${dir.path}/infra/boundary_policy.json').readAsString();
    expect(boundary, allOf(contains('"logs:PutLogEvents"'), contains('arn:aws:sqs:*:*:shop-prod-*')));
    expect(
      await File('${dir.path}/infra/cadence_infra.tf').readAsString(),
      contains('permissions_boundary = var.permissions_boundary'),
    );
    expect(
      await runCli(
        ['infra', 'export', '--format', 'terraform', '--wildcard-policy', '--name', 'shop-prod'],
        directory: dir,
        out: out,
        err: err,
        runner: FakeAppRunner(Pass(_withSocket)),
      ),
      exitOk,
    );
    final short = await File('${dir.path}/infra/deploy_policy.json').readAsString();
    expect(short, allOf(contains('"sqs:*"'), contains('arn:aws:sqs:*:*:shop-prod-*'), contains('"iam:CreateRole"')));
    expect(await export('cdk'), exitOk);
    expect(await export('json'), exitOk);
    for (final wrong in [
      ['--name', ''],
      ['--suffix', ''],
      ['--suffix', 'dev.1'],
      ['--partition', '*'],
    ]) {
      expect(
        await runCli(
          ['infra', 'export', '--format', 'terraform', ...wrong],
          directory: dir,
          out: out,
          err: err,
          runner: FakeAppRunner(Pass(_withSocket)),
        ),
        exitUsage,
        reason: '$wrong',
      );
    }
  });

  test('with --partition, each ARN of the policies has the partition', () async {
    final code = await runCli(
      ['infra', 'export', '--format', 'terraform', '--name', 'shop', '--partition', 'aws-us-gov'],
      directory: dir,
      out: out,
      err: err,
      runner: FakeAppRunner(Pass(_withSocket)),
    );
    expect(code, exitOk, reason: '$err');
    for (final file in ['deploy_policy.json', 'boundary_policy.json']) {
      final policy = await File('${dir.path}/infra/$file').readAsString();
      expect(policy, allOf(contains('arn:aws-us-gov:sqs:*:*:shop-*'), isNot(contains('arn:aws:'))));
    }
    final module = await File('${dir.path}/infra/cadence_infra.tf').readAsString();
    expect(module, allOf(isNot(contains('arn:aws:')), isNot(contains('.amazonaws.com/'))));
  });

  test('with --suffix, the command writes the policies for the names with the suffix', () async {
    final code = await runCli(
      ['infra', 'export', '--format', 'terraform', '--name', 'shop', '--suffix', 'dev'],
      directory: dir,
      out: out,
      err: err,
      runner: FakeAppRunner(Pass(_withSocket)),
    );
    expect(code, exitOk, reason: '$err');
    final policy = await File('${dir.path}/infra/deploy_policy.json').readAsString();
    final boundary = await File('${dir.path}/infra/boundary_policy.json').readAsString();
    expect(policy, allOf(contains('arn:aws:sqs:*:*:shop-*-dev'), contains('policy/shop-boundary-dev')));
    expect(boundary, contains('arn:aws:sqs:*:*:shop-*-dev'));
  });

  test(
    'the CDK template gives each function the secrets and the parameters, and the permission to read them',
    () async {
      expect(await export('cdk'), exitOk);
      final template = await File('${dir.path}/infra/cadence_infra.ts').readAsString();
      expect(
        template,
        allOf(
          contains('readonly secrets?: Record<string, secretsmanager.ISecret>;'),
          contains('readonly parameters?: Record<string, string>;'),
          contains('secret.grantRead(fn)'),
          contains("'ssm:GetParametersByPath'"),
        ),
      );
      expect(
        RegExp('grantConfig\\(').allMatches(template),
        hasLength(2),
        reason: 'the jobs function and each HTTP function',
      );
    },
  );

  test(
    'the Terraform template gives each function the secrets and the parameters, and the permission to read them',
    () async {
      expect(await export('terraform'), exitOk);
      final template = await File('${dir.path}/infra/cadence_infra.tf').readAsString();
      expect(
        template,
        allOf(
          contains('variable "secrets"'),
          contains('variable "parameters"'),
          contains('variable "kms_key_arns"'),
          contains('"secretsmanager:GetSecretValue"'),
          contains('"ssm:GetParametersByPath"'),
        ),
      );
      expect(RegExp('merge\\(var.environment, local.config,').allMatches(template), hasLength(2));
    },
  );

  test('the CDK template makes a WebSocket API for each socket endpoint, and lets the functions send', () async {
    expect(await export('cdk'), exitOk);
    final template = await File('${dir.path}/infra/cadence_infra.ts').readAsString();
    expect(
      template,
      allOf(
        contains('new apigw.WebSocketApi('),
        contains('new apigw.WebSocketStage('),
        contains("timeToLiveAttribute: 'ttl'"),
        contains("addEnvironment('AWS_ENDPOINT_URL_APIGATEWAYMANAGEMENTAPI', callbackUrl)"),
        contains('made.grantManageConnections(sender)'),
      ),
    );
  });

  test('the Terraform template makes a WebSocket API for each socket endpoint, and lets the functions send', () async {
    expect(await export('terraform'), exitOk);
    final template = await File('${dir.path}/infra/cadence_infra.tf').readAsString();
    expect(
      template,
      allOf(
        contains('protocol_type                = "WEBSOCKET"'),
        contains('resource "aws_dynamodb_table" "connections"'),
        contains('"execute-api:ManageConnections"'),
        contains('output "socket_endpoints"'),
      ),
    );
    expect(RegExp('local.shared_socket_env').allMatches(template), hasLength(2));
  });

  test('each template can turn off the default address of each API, and take the callback URL of a socket', () async {
    expect(await export('cdk'), exitOk);
    expect(await export('terraform'), exitOk);
    final cdk = await File('${dir.path}/infra/cadence_infra.ts').readAsString();
    final terraform = await File('${dir.path}/infra/cadence_infra.tf').readAsString();
    expect(
      cdk,
      allOf(
        contains("new apigw.HttpApi(this, 'Api', { disableExecuteApiEndpoint })"),
        contains('as apigw.CfnApi).disableExecuteApiEndpoint = disableExecuteApiEndpoint'),
        contains('props.socketCallbackUrls?.[socket.endpoint] ?? defaultUrl'),
      ),
    );
    expect(
      RegExp('disable_execute_api_endpoint = var.disable_execute_api_endpoint').allMatches(terraform),
      hasLength(2),
      reason: 'the HTTP API and each WebSocket API',
    );
    expect(terraform, contains('lookup(var.socket_callback_urls, name, "https://'));
  });

  test('the Terraform template puts the variable tags and the env on each resource that takes tags', () async {
    expect(await export('terraform'), exitOk);
    final template = await File('${dir.path}/infra/cadence_infra.tf').readAsString();
    expect(template, allOf(contains('variable "tags" {'), contains('variable "env" {')));
    expect(template, contains('tags         = merge(var.tags, { env = var.env })'));
    expect(RegExp(r'\n  tags = local.tags\n').allMatches(template), hasLength(12));
  });

  test('with the variable suffix, each name of the Terraform template ends with the suffix', () async {
    expect(await export('terraform'), exitOk);
    final template = await File('${dir.path}/infra/cadence_infra.tf').readAsString();
    final names = template.split('\n').where((line) => line.contains(r'${var.name}'));
    expect(names, hasLength(10));
    expect(names, everyElement(endsWith(r'${local.suffix}"')));
  });

  test('each template gives a queue a name that SQS accepts', () async {
    expect(await export('cdk'), exitOk);
    expect(await export('terraform'), exitOk);
    final cdk = await File('${dir.path}/infra/cadence_infra.ts').readAsString();
    final terraform = await File('${dir.path}/infra/cadence_infra.tf').readAsString();
    expect(cdk, contains("queue.replace(/[^A-Za-z0-9_-]/g, '-')"));
    expect(RegExp(r'replace\(each.key, "/\[\^A-Za-z0-9_-\]/", "-"\)').allMatches(terraform), hasLength(2));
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

  group('a schedule that EventBridge Scheduler cannot express', () {
    final jobs = {
      ...infraResult,
      'jobs': [
        {
          'name': 'Odd',
          'queue': 'reports',
          'timeoutSeconds': 60,
          'maxAttempts': 3,
          'schedule': {'every': 90, 'zone': 'UTC'},
        },
      ],
    };

    test('a template refuses it', () async {
      expect(await export('terraform', result: jobs), exitProblem);
      expect(err.toString(), contains('cannot express the schedules of these jobs: Odd'));
    });

    test('the JSON export keeps it', () async {
      expect(await export('json', result: jobs), exitOk);
    });
  });

  group('a name that AWS does not accept', () {
    Map<String, Object?> queues(List<String> names) => {
      ...infraResult,
      'queues': [
        for (final name in names) {'name': name, 'concurrency': 1},
      ],
    };

    for (final names in [
      ['a.b', 'a-b'],
      ['mail', 'Mail'],
      ['mail', 'mail-dead'],
      ['mail-dead', 'mail'],
    ]) {
      test('each template refuses the queues $names, which get one name', () async {
        for (final format in ['terraform', 'cdk']) {
          err.clear();
          expect(await export(format, result: queues(names)), exitProblem);
          expect('$err', contains('the queues ${names.first} and ${names.last} get the same name'));
        }
        expect(await export('json', result: queues(names)), exitOk);
      });
    }

    for (final name in ['Nightly Report', 'reports/daily']) {
      test('terraform refuses the schedule of the job $name', () async {
        final job = {...?infraResult['jobs']?.first as Map<String, Object?>?, 'name': name};
        final result = {
          ...infraResult,
          'jobs': [job],
        };
        expect(await export('terraform', result: result), exitProblem);
        expect('$err', contains('the job $name has a schedule'));
        expect(await export('cdk', result: result), exitOk);
      });
    }

    test('terraform refuses the function jobs, because the module makes a function with that name', () async {
      await File('${dir.path}/cadence.yaml').writeAsString(
        '$shop\nlambda:\n  functions:\n    jobs: [GetProduct]\n    api: "*"\n',
      );
      expect(await export('terraform', result: infraResult), exitProblem);
      expect('$err', contains('the function jobs has the name'));
      expect(await export('cdk', result: infraResult), exitOk);
    });
  });

  test('refuses an unknown format', () async {
    expect(await export('pulumi'), exitUsage);
  });

  test('refuses an empty --out', () async {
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
      await File('$root/function.zip').writeAsBytes(_emptyZip);
      await File('$root/main.tf').writeAsString(_mainTf);
      for (final arguments in [
        ['init', '-backend=false', '-input=false', '-no-color'],
        ['fmt', '-check', '-recursive'],
        ['validate', '-no-color'],
      ]) {
        final step = await run(terraform!, arguments, root);
        expect(step.exitCode, 0, reason: '${step.stdout}${step.stderr}');
      }
      final plan = await run(terraform!, ['plan', '-refresh=false', '-input=false', '-no-color'], root);
      expect(plan.exitCode, 0, reason: '${plan.stdout}${plan.stderr}');
      // The variables of a function include the queue URLs, so plan shows them only after apply. The policy is known.
      expect(
        plan.stdout,
        allOf([
          contains('Plan: 34 to add'),
          contains('"shop-cadence-outbox-dead-dev"'),
          contains('"shop-lambda-dev"'),
          contains('"shop-dev"'),
          matches(RegExp(r'"env"\s+=\s+"prod"')),
          contains('"WEBSOCKET"'),
          isNot(matches(RegExp(r'disable_execute_api_endpoint\s+= false'))),
          contains('"secretsmanager:GetSecretValue"'),
          contains('arn:aws:ssm:ap-southeast-2:*:parameter/shop/prod/*'),
          contains('cron(0 3 * * ? *)'),
          matches(RegExp(r'maximum_concurrency\s+=\s+2')),
        ]),
      );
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
      await File('$root/app.ts').writeAsString(_appTs);
      await File('$root/tsconfig.json').writeAsString(jsonEncode(_tsconfig));
      final compile = await run('node', ['node_modules/typescript/bin/tsc', '-p', '.'], root);
      expect(compile.exitCode, 0, reason: '${compile.stdout}${compile.stderr}');
      final synth = await run('node', ['out/app.js'], root);
      expect(synth.exitCode, 0, reason: '${synth.stdout}${synth.stderr}');
      final template =
          jsonDecode(await File('$root/cdk.out/Shop.template.json').readAsString()) as Map<String, Object?>;
      final resources = (template['Resources']! as Map<String, Object?>).values.cast<Map<String, Object?>>();
      Iterable<Map<String, Object?>> of(String type) => resources
          .where((resource) => resource['Type'] == type)
          .map((resource) => resource['Properties']! as Map<String, Object?>);
      final variables = of(
        'AWS::Lambda::Function',
      ).map((function) => (function['Environment']! as Map)['Variables']! as Map);
      expect(variables, hasLength(3));
      expect(
        variables,
        everyElement(allOf(containsPair('SHOP_PARAMETERS', '/shop/prod/'), contains('DATABASE_SECRET'))),
      );
      expect(
        jsonEncode(of('AWS::IAM::Policy').toList()),
        allOf(
          contains('secretsmanager:GetSecretValue'),
          contains('ssm:GetParametersByPath'),
          contains(':parameter/shop/prod/*'),
        ),
      );
      final routes = of('AWS::ApiGatewayV2::Route');
      expect(
        {for (final route in routes) route['RouteKey']},
        containsAll([r'$connect', r'$default', r'$disconnect']),
      );
      expect(of('AWS::ApiGatewayV2::Api').where((api) => api['ProtocolType'] == 'WEBSOCKET'), hasLength(1));
      expect(of('AWS::ApiGatewayV2::Api').map((api) => api['DisableExecuteApiEndpoint']), [true, true]);
      expect(
        variables.map((function) => function['AWS_ENDPOINT_URL_APIGATEWAYMANAGEMENTAPI']),
        everyElement('https://live.example.com'),
      );
      expect(of('AWS::DynamoDB::Table'), hasLength(1));
      final tables = resources.where((resource) => resource['Type'] == 'AWS::DynamoDB::Table');
      expect(tables.single['DeletionPolicy'], 'Delete', reason: 'a delete of the stack deletes the table');
      expect(
        Map.fromEntries(
          routes
              .where((route) => !'${route['RouteKey']}'.startsWith(r'$'))
              .map((route) => MapEntry(route['RouteKey'], route['AuthorizationType'])),
        ),
        {'GET /products/{productId}': 'NONE', 'POST /products': 'JWT', 'GET /products/export': 'JWT'},
      );
      expect(of('AWS::Scheduler::Schedule').single['ScheduleExpression'], 'cron(0 3 * * ? *)');
      expect(of('AWS::SQS::Queue'), hasLength(4));
      expect(
        of('AWS::Lambda::EventSourceMapping').map((mapping) => mapping['ScalingConfig']),
        everyElement({'MaximumConcurrency': 2}),
      );
      expect(
        {for (final queue in of('AWS::SQS::Queue')) queue['QueueName']},
        containsAll(['shop-cadence-outbox-dev', 'shop-cadence-outbox-dead-dev']),
      );
      expect(
        of('AWS::Lambda::Function').map((function) => function['Tags']),
        everyElement(contains(equals({'Key': 'env', 'Value': 'prod'}))),
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
