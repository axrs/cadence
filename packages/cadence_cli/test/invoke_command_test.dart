import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/invoke_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

/// An API Gateway HTTP API (v2) event for `GET /products/{productId}`.
Map<String, Object?> _event(String path) => {
  'version': '2.0',
  'routeKey': r'$default',
  'rawPath': path,
  'rawQueryString': '',
  'headers': {'accept': 'application/json', 'host': 'shop.example.com'},
  'requestContext': {
    'accountId': '123456789012',
    'apiId': 'shop',
    'domainName': 'shop.example.com',
    'http': {'method': 'GET', 'path': path, 'protocol': 'HTTP/1.1', 'sourceIp': '203.0.113.7', 'userAgent': 'test'},
    'requestId': 'req-1',
    'routeKey': r'$default',
    'stage': r'$default',
    'time': '09/Dec/2026:10:00:00 +0000',
    'timeEpoch': 1796810400000,
  },
  'isBase64Encoded': false,
};

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;
  late File event;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    event = File('${dir.path}/event.json');
    await event.writeAsString(jsonEncode(_event('/products/prd_1')));
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> cli(List<String> arguments, FakeAppRunner runner) =>
      runCli(arguments, directory: dir, out: out, err: err, runner: runner);

  test('runs the invoke runner with the path of the event, and writes the reply as JSON', () async {
    final runner = FakeAppRunner(
      const Pass({
        'issues': <Object?>[],
        'reply': {'statusCode': 404, 'body': '{}'},
      }),
    );
    expect(await cli(['invoke', event.path], runner), exitOk);
    final (name, source) = runner.runs.single;
    expect(name, 'invoke');
    expect(source, contains("import 'package:cadence_lambda/cadence_lambda.dart' as lambda;"));
    expect(source, contains(jsonEncode(event.absolute.path).replaceAll(r'$', r'\$')));
    expect(source, contains('lambda.answerJobs(JobRunner.of(app), invocation)'));
    expect(jsonDecode(out.toString()), {'statusCode': 404, 'body': '{}'});
  });

  test('writes the issues of an event that the adapter refused', () async {
    final runner = FakeAppRunner(
      const Pass({
        'issues': <Object?>[],
        'refused': [
          {'code': 'cadence.malformed', 'pointer': '', 'reason': 'No event format recognises the event.'},
        ],
      }),
    );
    expect(await cli(['invoke', event.path], runner), exitProblem);
    expect(err.toString(), contains('The Lambda adapter refused the event:'));
    expect(err.toString(), contains('  - cadence.malformed: No event format recognises the event.'));
  });

  test('a file that is not a JSON object does not run the app', () async {
    final runner = FakeAppRunner(const Pass({'issues': <Object?>[]}));
    await event.writeAsString('[1, 2]');
    expect(await cli(['invoke', event.path], runner), exitProblem);
    expect(await cli(['invoke', '${dir.path}/none.json'], runner), exitProblem);
    expect(runner.runs, isEmpty);
  });

  test('needs the file of the event', () async {
    expect(await cli(const ['invoke'], FakeAppRunner(const Pass({}))), exitUsage);
    expect(await cli(['invoke', event.path, '--json'], FakeAppRunner(const Pass({}))), exitUsage);
  });

  test(
    'gives an API Gateway v2 event to the example shop through the Lambda adapter',
    tags: 'e2e',
    () async {
      final service = shopDirectory.absolute;
      final config = (await CadenceConfig.load(directory: service)).valueOrNull!;
      Future<Map<String, Object?>> invoked(String path) async {
        await event.writeAsString(jsonEncode(_event(path)));
        out.clear();
        final code = await invoke(
          config,
          event.path,
          directory: service,
          runner: const DartAppRunner(),
          out: out,
          err: err,
        );
        expect(err.toString(), isEmpty);
        expect(code, exitOk);
        return jsonDecode(out.toString()) as Map<String, Object?>;
      }

      final missing = await invoked('/products/prd_1');
      expect(missing['statusCode'], 404);
      expect(missing['headers'], containsPair('content-type', startsWith('application/problem+json')));
      final wrong = await invoked('/products/lamp');
      expect(wrong['statusCode'], 422);
      expect(wrong['body'], contains('cadence.invalid_format'));

      await event.writeAsString(
        jsonEncode({
          'Records': [
            {'messageId': 'm1', 'eventSource': 'aws:sqs', 'body': '{}'},
          ],
        }),
      );
      out.clear();
      final code = await invoke(
        config,
        event.path,
        directory: service,
        runner: const DartAppRunner(),
        out: out,
        err: err,
      );
      expect(code, exitProblem);
      expect(err.toString(), contains('The event is for jobs, and the app has no jobs.'));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
