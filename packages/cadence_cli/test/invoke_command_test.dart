import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/invoke_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

/// An API Gateway HTTP API (v2) event for the [method] and the [path].
Map<String, Object?> _event(String path, {String method = 'GET'}) => {
  'version': '2.0',
  'routeKey': r'$default',
  'rawPath': path,
  'rawQueryString': '',
  'headers': {'accept': 'application/json', 'host': 'shop.example.com'},
  'requestContext': {
    'accountId': '123456789012',
    'apiId': 'shop',
    'domainName': 'shop.example.com',
    'http': {'method': method, 'path': path, 'protocol': 'HTTP/1.1', 'sourceIp': '203.0.113.7', 'userAgent': 'test'},
    'requestId': 'req-1',
    'routeKey': r'$default',
    'stage': r'$default',
    'time': '09/Dec/2026:10:00:00 +0000',
    'timeEpoch': 1796810400000,
  },
  'isBase64Encoded': false,
};

/// An SQS event with one message.
const _sqsEvent = {
  'Records': [
    {'messageId': 'm1', 'eventSource': 'aws:sqs', 'body': '{}'},
  ],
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

  group('invoke of an event', () {
    late FakeAppRunner runner;
    late int code;
    setUp(() async {
      runner = FakeAppRunner(
        const Pass({
          'issues': <Object?>[],
          'reply': {'statusCode': 404, 'body': '{}'},
        }),
      );
      code = await cli(['invoke', event.path], runner);
    });

    test('runs the invoke runner with the path of the event', () {
      final (name, source) = runner.runs.single;
      expect(name, 'invoke');
      expect(
        source,
        allOf(
          contains("import 'package:cadence_lambda/cadence_lambda.dart' as lambda;"),
          contains(jsonEncode(event.absolute.path).replaceAll(r'$', r'\$')),
          contains('lambda.answerJobs(JobRunner.of(app), invocation)'),
        ),
      );
    });

    test('writes the reply as JSON', () {
      expect(code, exitOk);
      expect(jsonDecode(out.toString()), {'statusCode': 404, 'body': '{}'});
    });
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
      final config = (await loadCadenceConfig(directory: service)).valueOrNull!;
      // Writes the [data] of an event, invokes the app with it, and gives the exit code.
      Future<int> invoked(Object? data) async {
        await event.writeAsString(jsonEncode(data));
        out.clear();
        return invoke(config, event.path, directory: service, runner: const DartAppRunner(), out: out, err: err);
      }

      Map<String, Object?> reply() => jsonDecode(out.toString()) as Map<String, Object?>;

      expect((await invoked(_event('/products/prd_1')), err.toString()), (exitOk, ''));
      expect(
        reply(),
        allOf(
          containsPair('statusCode', 404),
          containsPair('headers', containsPair('content-type', startsWith('application/problem+json'))),
        ),
      );
      expect(await invoked(_event('/products/lamp')), exitOk);
      expect(reply(), allOf(containsPair('statusCode', 422), containsPair('body', contains('cadence.invalid_format'))));
      expect(await invoked(_event('/products', method: 'POST')), exitOk);
      expect(reply(), containsPair('statusCode', 401));
      expect(await invoked(_sqsEvent), exitProblem);
      expect(err.toString(), contains('The event is for jobs, and the app has no jobs.'));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'gives an SQS event to the jobs of the export recipe, and the job runs and reports its failure',
    tags: 'e2e',
    () async {
      final service = Directory('../../examples/cookbook/export_operation').absolute;
      final config = (await loadCadenceConfig(directory: service)).valueOrNull!;
      final job = jsonEncode({
        'jobId': 'job_1',
        'name': 'ExportOrders',
        'input': '2026-11',
        'enqueuedAt': '2026-12-16T09:00:00.000Z',
        'dueAt': '2026-12-16T09:00:00.000Z',
        'queue': 'default',
      });
      await event.writeAsString(
        jsonEncode({
          'Records': [
            {
              'messageId': 'm1',
              'eventSource': 'aws:sqs',
              'body': job,
              'attributes': {'ApproximateReceiveCount': '1'},
            },
          ],
        }),
      );
      final code = await invoke(
        config,
        event.path,
        directory: service,
        runner: const DartAppRunner(),
        out: out,
        err: err,
      );
      expect((code, err.toString()), (exitOk, ''));
      // The tooling root has no orders, so the job runs and fails with `NotFound`. SQS gets the message back.
      expect(jsonDecode(out.toString()), {
        'batchItemFailures': [
          {'itemIdentifier': 'm1'},
        ],
      });
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
