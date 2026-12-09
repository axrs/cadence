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

/// An explorer of a store with a trace of req_1, which `explorer --env` serves on a free port.
final class _Explorer {
  _Explorer._(this.url, this._stop, this._served);

  /// The address of the explorer.
  final Uri url;
  final Completer<void> _stop;
  final Future<int> _served;

  /// Starts the explorer, and waits until it listens.
  static Future<_Explorer> start(StringBuffer out, StringBuffer err, {String namespace = 'cadence'}) async {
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
      namespace: namespace,
    );
    return _Explorer._(await listening.future, stop, served);
  }

  /// Stops the explorer, and gives its exit code.
  Future<int> stop() {
    if (!_stop.isCompleted) _stop.complete();
    return _served;
  }
}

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
    test('${arguments.join(' ')} gives 64', () async {
      expect(await runCli(arguments, directory: dir, out: out, err: err), exitUsage);
    });
  }

  test('explorer --env has the port 8080 if no --port is given', () {
    expect(EnvOptions.parse('explorer', ['--env', 'prod'])?.port, 8080);
  });

  test('trace --env reads the request id and --json', () {
    final options = EnvOptions.parse('trace', ['req_1', '--json', '--env', 'prod'])!;
    expect((options.environment, options.requestId, options.json), ('prod', 'req_1', true));
  });

  group('the trace store of an environment', () {
    late CadenceConfig config;
    setUp(() async => config = (await loadCadenceConfig(directory: dir)).valueOrNull!);

    test('is the S3 location in cadence.yaml, in its region', () {
      final store = environmentTraces(config, 'prod', environment: keys).valueOrNull! as S3TraceStore;
      expect((store.bucket, store.prefix), ('shop-traces', 'prod/'));
      expect(store.client.endpoint.host, 's3.ap-southeast-2.amazonaws.com');
    });

    for (final (name, environment, variables, matcher) in [
      (
        'an environment that is not there',
        'qa',
        keys,
        hasIssue(code: 'cadence.required', pointer: '/body/environments/qa'),
      ),
      (
        'a location that is not S3',
        'broken',
        keys,
        hasIssue(code: 'cadence.required', pointer: '/body/environments/broken/traces'),
      ),
      ('no AWS keys', 'prod', const <String, String>{}, hasIssue(code: 'cadence.required')),
    ]) {
      test('of $name is a Fail', () {
        expect(environmentTraces(config, environment, environment: variables), isFail(matcher));
      });
    }

    test('of an environment that is not there gives 78 to trace --env', () async {
      expect(
        await runCli(['trace', 'req_1', '--env', 'qa'], directory: dir, out: out, err: err, environment: keys),
        exitConfig,
      );
      expect(err.toString(), contains('the environment qa has no trace store'));
    });
  });

  group('trace --env with a trace of req_1', () {
    late RingBufferTraceStore traces;
    setUp(() async {
      traces = RingBufferTraceStore();
      await traces.save(stored('req_1', status: 404));
    });

    test('writes the trace as text', () async {
      expect(await traceFromEnvironment(traces, 'req_1', name: 'prod', out: out, err: err), exitOk);
      expect(out.toString(), contains('404'));
    });

    test('writes the trace as JSON', () async {
      expect(await traceFromEnvironment(traces, 'req_1', name: 'prod', out: out, err: err, json: true), exitOk);
      expect((jsonDecode(out.toString()) as Map<String, Object?>)['requestId'], 'req_1');
    });

    test('a missing trace gives 1', () async {
      expect(await traceFromEnvironment(traces, 'req_2', name: 'prod', out: out, err: err), exitProblem);
      expect(err.toString(), contains('the trace store of prod has no trace of the request req_2'));
    });
  });

  group('explorer --env with a namespace', () {
    late _Explorer explorer;
    setUp(() async => explorer = await _Explorer.start(out, err, namespace: 'shop'));
    tearDown(() => explorer.stop());

    test('serves the explorer at /_<namespace>', () async {
      expect(explorer.url.path, '/_shop');
      final (pageStatus, page) = await get(explorer.url.resolve('/_shop/traces/req_1'));
      expect((pageStatus, page.contains('/_shop/explorer.js'), page.contains('/_cadence')), (200, true, false));
    });

    test('serves the script with the API at /_<namespace>', () async {
      final (scriptStatus, script) = await get(explorer.url.resolve('/_shop/explorer.js'));
      expect((scriptStatus, script.contains('/_shop/api/requests'), script.contains('/_cadence')), (200, true, false));
    });

    test('serves the API at /_<namespace> only', () async {
      expect((await get(explorer.url.resolve('/_shop/api/requests'))).$2, contains('req_1'));
      expect((await get(explorer.url.resolve('/_cadence/api/requests'))).$1, 404);
    });
  });

  test('explorerAssetIn changes only the paths of the explorer', () {
    expect(explorerAssetIn(explorerHtml, 'cadence'), explorerHtml);
    expect(explorerAssetIn(explorerScript, 'shop'), isNot(contains('/_cadence')));
    expect(explorerAssetIn(explorerHtml, 'shop'), contains('cadence explorer'));
  });

  group('explorer --env', () {
    late _Explorer explorer;
    setUp(() async => explorer = await _Explorer.start(out, err));
    tearDown(() => explorer.stop());

    test('serves the page and the script, and writes its address', () async {
      final (pageStatus, page) = await get(explorer.url.resolve('/_cadence/traces/req_1'));
      expect((pageStatus, page.contains('cadence explorer')), (200, true));
      expect((await get(explorer.url.resolve('/_cadence/explorer.js'))).$1, 200);
      expect(out.toString(), contains('Explorer: ${explorer.url}'));
    });

    test('serves the requests of the store', () async {
      final (requestsStatus, requests) = await get(explorer.url.resolve('/_cadence/api/requests'));
      expect((requestsStatus, requests.contains('req_1')), (200, true));
    });

    test('serves the traces of the store, and 404 for a trace that is not there', () async {
      final (traceStatus, trace) = await get(explorer.url.resolve('/_cadence/api/traces/req_1'));
      expect((traceStatus, (jsonDecode(trace) as Map<String, Object?>)['status']), (200, 500));
      expect((await get(explorer.url.resolve('/_cadence/api/traces/req_9'))).$1, 404);
    });

    test('stops, and gives 0', () async {
      expect(await explorer.stop(), exitOk);
    });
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
