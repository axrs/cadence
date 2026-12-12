import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/outbox_env_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';
import 'support/fake_app_runner.dart';

const keys = {'AWS_ACCESS_KEY_ID': 'a', 'AWS_SECRET_ACCESS_KEY': 'b'};

EffectEnvelope envelope(String id, DateTime at) => EffectEnvelope(
  effectId: EffectId(id),
  type: 'ProductCreated',
  data: {'id': 'prd_$id'},
  eager: false,
  requestId: RequestId('req_$id'),
  endpoint: 'CreateProduct',
  recordedAt: at,
);

/// Makes the outbox table, and waits until the table and its index are `ACTIVE`.
Future<void> createOutbox(DynamoDbClient client, String table) async {
  expect(await client('CreateTable', DynamoOutboxStore.tableDefinition(table)), isPass());
  for (var attempt = 0; attempt < 100; attempt++) {
    final described = await client('DescribeTable', {'TableName': table});
    if (described case Pass(
      value: {'Table': {'TableStatus': 'ACTIVE', 'GlobalSecondaryIndexes': final List<Object?> indexes}},
    ) when indexes.every((index) => (index! as Map<String, Object?>)['IndexStatus'] == 'ACTIVE')) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  fail('the table $table is not ACTIVE');
}

/// Records two entries five minutes ago in the outbox [table], and makes the first entry dead.
Future<void> _recordOneOpenAndOneDead(DynamoDbClient client, String table) async {
  final recorded = DateTime.now().toUtc().subtract(const Duration(minutes: 5));
  final work = BatchedUnitOfWork<DynamoDbClient, DynamoOutboxStore>(
    client: (root) => root,
    bind: (root, batch, work) => DynamoOutboxStore(client: root, table: table, batch: batch),
  );
  final begun = (await work.begin(client, requestId: 'req')).valueOrNull!;
  await begun.deps.append([envelope('eff_1', recorded), envelope('eff_2', recorded)]);
  expect(await begun.commit(), isPass());
  final relay = DynamoOutboxStore(client: client, table: table);
  await relay.claim(limit: 1, lease: const Duration(minutes: 1), eagerGrace: .zero);
  await relay.dead(const EffectId('eff_1'), issues: Issues.single(const UpstreamFailed('mail')));
}

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    await File('${dir.path}/cadence.yaml').writeAsString(
      '$shop\nenvironments:\n  prod: { outbox: shop-outbox, region: ap-southeast-2 }\n  bare: { region: ap-southeast-2 }\n',
    );
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  for (final arguments in [
    ['outbox'],
    ['outbox', '--failed'],
    ['outbox', '--env', 'prod', '--limit', '0'],
    ['outbox', '--env', 'prod', 'extra'],
    ['outbox', '--env', 'prod', '--failed', '--failed'],
  ]) {
    test('${arguments.join(' ')} gives 64', () async {
      expect(await runCli(arguments, directory: dir, out: out, err: err), exitUsage);
    });
  }

  test('parse reads the environment, --failed, the limit and --json', () {
    final options = OutboxOptions.tryParse(['--failed', '--env', 'prod', '--limit', '5', '--json'])!;
    expect((options.environment, options.failed, options.limit, options.json), ('prod', true, 5, true));
  });

  test('the outbox of an environment is its DynamoDB table, in its region', () async {
    final config = (await loadCadenceConfig(directory: dir)).valueOrNull!;
    final store = environmentOutbox(config, 'prod', environment: keys).valueOrNull!;
    expect((store.table, store.client.endpoint.host), ('shop-outbox', 'dynamodb.ap-southeast-2.amazonaws.com'));
  });

  test('an environment with no outbox is a Fail, and gives 78', () async {
    final config = (await loadCadenceConfig(directory: dir)).valueOrNull!;
    expect(environmentOutbox(config, 'bare', environment: keys), isFail(hasIssue(code: 'cadence.required')));
    expect(
      await runCli(['outbox', '--env', 'bare'], directory: dir, out: out, err: err, environment: keys),
      exitConfig,
    );
    expect(err.toString(), contains('the environment bare has no outbox'));
  });

  group('on the AWS Emulator', skip: noEmulator, () {
    useEmulator();

    test(
      'outbox --env writes the open entries with the lag, and --failed the dead entries, on the AWS Emulator',
      () async {
        final client = DynamoDbClient.fromEnvironment(environment: emulator).valueOrNull!;
        final table = 'cadence_outbox_${Random().nextInt(1 << 30)}';
        await createOutbox(client, table);
        await _recordOneOpenAndOneDead(client, table);
        await File('${dir.path}/cadence.yaml').writeAsString(
          '$shop\nenvironments:\n  qa: { outbox: $table, region: us-east-1 }\n',
        );
        Future<int> run(List<String> arguments) =>
            runCli(['outbox', '--env', 'qa', ...arguments], directory: dir, out: out, err: err, environment: emulator);

        expect(await run([]), exitOk, reason: '$err');
        expect(out.toString(), allOf(contains('Lag: 5m'), contains('eff_2  ProductCreated  CreateProduct  pending')));
        out.clear();
        expect(await run(['--failed', '--json']), exitOk, reason: '$err');
        final failed = jsonDecode(out.toString()) as Map<String, Object?>;
        final entries = failed['entries']! as List<Object?>;
        expect((entries.single! as Map<String, Object?>)['issues'], ['cadence.upstream_failed']);
        await client('DeleteTable', {'TableName': table});
        client.close();
      },
    );
  });
}
