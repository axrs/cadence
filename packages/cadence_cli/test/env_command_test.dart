import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/env_command.dart';
import 'package:cadence_cli/src/explorer_assets.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

/// The shop configuration with two environments.
const shopWithEnvironments =
    '''
$shop
environments:
  prod: { traces: s3://shop-traces/prod, region: ap-southeast-2 }
  broken: { traces: https://shop-traces/prod }
''';

const keys = {'AWS_ACCESS_KEY_ID': 'a', 'AWS_SECRET_ACCESS_KEY': 'b'};

StoredTrace stored(String requestId, {int status = 200}) => StoredTrace.of(
  DecisionTrace(
    requestId: RequestId(requestId),
    startedAt: DateTime.utc(2026, 12, 9, 12),
    duration: const Duration(milliseconds: 3),
    status: status,
    terminalNode: .isServiceAvailable,
    steps: const [],
  ),
).valueOrNull!;

/// Gives the status and the text of `GET` [url].
Future<(int, String)> get(Uri url) async {
  final http = HttpClient();
  try {
    final response = await (await http.getUrl(url)).close();
    return (response.statusCode, await utf8.decodeStream(response));
  } finally {
    http.close(force: true);
  }
}

/// The variables of the AWS SDKs for the AWS Emulator in the folder of `CADENCE_AWS_EMULATOR`, or `null`.
final Map<String, String>? emulator = () {
  final folder = Platform.environment['CADENCE_AWS_EMULATOR'];
  if (folder == null || folder.isEmpty) return null;
  String value(String file, String key) => File('$folder/$file')
      .readAsLinesSync()
      .map((line) => line.split('='))
      .firstWhere((parts) => parts.length == 2 && parts.first.trim() == key)
      .last
      .trim();
  return {
    'AWS_ENDPOINT_URL': value('config', 'endpoint_url'),
    'AWS_ACCESS_KEY_ID': value('emulator_credentials', 'aws_access_key_id'),
    'AWS_SECRET_ACCESS_KEY': value('emulator_credentials', 'aws_secret_access_key'),
    'AWS_REGION': 'us-east-1',
    'AWS_CA_BUNDLE': '$folder/ca.pem',
  };
}();

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    await File('${dir.path}/cadence.yaml').writeAsString(shopWithEnvironments);
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  test('--env is necessary, and each command takes only its own options', () async {
    for (final arguments in [
      ['explorer'],
      ['explorer', '--port', '80'],
      ['explorer', '--env', 'prod', 'extra'],
      ['explorer', '--env', 'prod', '--json'],
      ['explorer', '--env', 'prod', '--port', 'x'],
      ['trace', '--env', 'prod'],
      ['trace', 'req_1', '--env'],
      ['trace', 'req_1', '--env', 'prod', '--port', '1'],
    ]) {
      expect(
        await runCli(arguments, directory: dir, out: out, err: err),
        exitUsage,
        reason: '$arguments',
      );
    }
    expect(EnvOptions.parse('explorer', ['--env', 'prod'])?.port, 8080);
    final options = EnvOptions.parse('trace', ['req_1', '--json', '--env', 'prod'])!;
    expect((options.environment, options.requestId, options.json), ('prod', 'req_1', true));
  });

  test('the trace store of an environment is the S3 location in cadence.yaml, in its region', () async {
    final config = (await CadenceConfig.load(directory: dir)).valueOrNull!;
    final store = environmentTraces(config, 'prod', environment: keys).valueOrNull! as S3TraceStore;
    expect((store.bucket, store.prefix), ('shop-traces', 'prod/'));
    expect(store.client.endpoint.host, 's3.ap-southeast-2.amazonaws.com');
    expect(
      environmentTraces(config, 'qa', environment: keys),
      isFail(hasIssue(code: 'cadence.required', pointer: '/body/environments/qa')),
    );
    expect(
      environmentTraces(config, 'broken', environment: keys),
      isFail(hasIssue(code: 'cadence.required', pointer: '/body/environments/broken/traces')),
    );
    expect(environmentTraces(config, 'prod', environment: const {}), isFail(hasIssue(code: 'cadence.required')));
    expect(
      await runCli(['trace', 'req_1', '--env', 'qa'], directory: dir, out: out, err: err, environment: keys),
      exitConfig,
    );
    expect(err.toString(), contains('the environment qa has no trace store'));
  });

  test('trace --env writes a trace of the store as text or JSON, and a missing trace gives 1', () async {
    final traces = RingBufferTraceStore();
    await traces.save(stored('req_1', status: 404));
    expect(await traceFromEnvironment(traces, 'req_1', name: 'prod', out: out, err: err), exitOk);
    expect(out.toString(), contains('404'));
    final json = StringBuffer();
    expect(await traceFromEnvironment(traces, 'req_1', name: 'prod', out: json, err: err, json: true), exitOk);
    expect((jsonDecode(json.toString()) as Map<String, Object?>)['requestId'], 'req_1');
    expect(await traceFromEnvironment(traces, 'req_2', name: 'prod', out: out, err: err), exitProblem);
    expect(err.toString(), contains('the trace store of prod has no trace of the request req_2'));
  });

  test('with a namespace, explorer --env serves the explorer and its API at /_<namespace>', () async {
    final traces = RingBufferTraceStore();
    await traces.save(stored('req_1', status: 500));
    final stop = Completer<void>();
    final listening = Completer<Uri>();
    final served = explorerFromEnvironment(
      traces,
      name: 'prod',
      out: out,
      err: err,
      port: 0,
      stop: stop.future,
      listening: listening.complete,
      namespace: 'shop',
    );
    final explorer = await listening.future;
    expect(explorer.path, '/_shop');
    final (pageStatus, page) = await get(explorer.resolve('/_shop/traces/req_1'));
    expect((pageStatus, page.contains('/_shop/explorer.js'), page.contains('/_cadence')), (200, true, false));
    final (scriptStatus, script) = await get(explorer.resolve('/_shop/explorer.js'));
    expect((scriptStatus, script.contains('/_shop/api/requests'), script.contains('/_cadence')), (200, true, false));
    expect((await get(explorer.resolve('/_shop/api/requests'))).$2, contains('req_1'));
    expect((await get(explorer.resolve('/_cadence/api/requests'))).$1, 404);
    stop.complete();
    expect(await served, exitOk);
  });

  test('explorerAssetIn changes only the paths of the explorer', () {
    expect(explorerAssetIn(explorerHtml, 'cadence'), explorerHtml);
    expect(explorerAssetIn(explorerScript, 'shop'), isNot(contains('/_cadence')));
    expect(explorerAssetIn(explorerHtml, 'shop'), contains('cadence explorer'));
  });

  test('explorer --env serves the page, the requests and the traces of the store, and stops', () async {
    final traces = RingBufferTraceStore();
    await traces.save(stored('req_1', status: 500));
    final stop = Completer<void>();
    final listening = Completer<Uri>();
    final served = explorerFromEnvironment(
      traces,
      name: 'prod',
      out: out,
      err: err,
      port: 0,
      stop: stop.future,
      listening: listening.complete,
    );
    final explorer = await listening.future;
    final (pageStatus, page) = await get(explorer.resolve('/_cadence/traces/req_1'));
    expect(pageStatus, 200);
    expect(page, contains('cadence explorer'));
    expect((await get(explorer.resolve('/_cadence/explorer.js'))).$1, 200);
    final (requestsStatus, requests) = await get(explorer.resolve('/_cadence/api/requests'));
    expect(requestsStatus, 200);
    expect(requests, contains('req_1'));
    final (traceStatus, trace) = await get(explorer.resolve('/_cadence/api/traces/req_1'));
    expect((traceStatus, (jsonDecode(trace) as Map<String, Object?>)['status']), (200, 500));
    expect((await get(explorer.resolve('/_cadence/api/traces/req_9'))).$1, 404);
    expect(out.toString(), contains('Explorer: $explorer'));
    stop.complete();
    expect(await served, exitOk);
  });

  test(
    'trace --env reads a trace from S3 on the AWS Emulator',
    skip: emulator == null ? 'set CADENCE_AWS_EMULATOR to run' : null,
    () async {
      final environment = emulator!;
      final bucket = 'cadence-env-${Random().nextInt(1 << 30)}';
      final client = S3Client.fromEnvironment(environment: environment).valueOrNull!;
      expect(await client.send(bucket, '', method: 'PUT'), isPass());
      await S3TraceStore(client: client, bucket: bucket, prefix: 'qa/').save(stored('req_1', status: 418));
      await File('${dir.path}/cadence.yaml').writeAsString('$shop\nenvironments:\n  qa: { traces: s3://$bucket/qa }\n');
      final code = await runCli(
        ['trace', 'req_1', '--env', 'qa', '--json'],
        directory: dir,
        out: out,
        err: err,
        environment: environment,
      );
      expect(code, exitOk, reason: '$err');
      expect((jsonDecode(out.toString()) as Map<String, Object?>)['status'], 418);
    },
  );
}
