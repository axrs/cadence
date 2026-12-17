import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/infra_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

Map<String, Object?> _route(String endpoint, String routeKey, {String authentication = 'required'}) => {
  'endpoint': endpoint,
  'method': routeKey.split(' ').first,
  'path': routeKey.split(' ').last,
  'routeKey': routeKey,
  'authentication': authentication,
  'scopes': <Object?>[],
  'streams': false,
  'rateLimits': <Object?>[],
  'versioned': false,
};

final infraResult = {
  'issues': <Object?>[],
  'routes': [
    _route('GetProduct', 'GET /products/{productId}', authentication: 'none'),
    _route('CreateProduct', 'POST /products'),
    _route('ExportProducts', 'GET /products/export'),
  ],
  'queues': [
    {'name': 'reports', 'concurrency': 2},
  ],
  'jobs': [
    {
      'name': 'Nightly',
      'queue': 'reports',
      'timeoutSeconds': 60,
      'maxAttempts': 5,
      'schedule': {'cron': '0 3 * * *', 'zone': 'Australia/Brisbane'},
    },
    {'name': 'Mail', 'queue': 'reports', 'timeoutSeconds': 900, 'maxAttempts': 3},
  ],
};

void main() {
  group('schedulerExpressions', () {
    test('a cron expression gets a year and a ? day', () {
      expect(schedulerExpressions({'cron': '0 3 * * *'}), ['cron(0 3 * * ? *)']);
      expect(schedulerExpressions({'cron': '30 9 1 * *'}), ['cron(30 9 1 * ? *)']);
    });

    test('a macro becomes the cron expression of its five fields', () {
      expect(schedulerExpressions({'cron': '@daily'}), ['cron(0 0 * * ? *)']);
      expect(schedulerExpressions({'cron': '@hourly'}), ['cron(0 * * * ? *)']);
      expect(schedulerExpressions({'cron': ' @Weekly '}), ['cron(0 0 ? * SUN *)']);
      expect(schedulerExpressions({'cron': '@monthly'}), ['cron(0 0 1 * ? *)']);
      expect(schedulerExpressions({'cron': '@yearly'}), ['cron(0 0 1 1 ? *)']);
    });

    test('the days of the week become names, because EventBridge counts from 1', () {
      expect(schedulerExpressions({'cron': '0 9 * * 1-5'}), ['cron(0 9 ? * MON-FRI *)']);
      expect(schedulerExpressions({'cron': '0 9 * * 0,7'}), ['cron(0 9 ? * SUN,SUN *)']);
      expect(schedulerExpressions({'cron': '*/15 9 * * SAT'}), ['cron(*/15 9 ? * SAT *)']);
    });

    test('both days, an interval of seconds and a wrong expression cannot be expressed', () {
      expect(schedulerExpressions({'cron': '0 9 1 * 1'}), isNull);
      expect(schedulerExpressions({'cron': '0 9 * *'}), isNull);
      expect(schedulerExpressions({'every': 90}), isNull);
      expect(schedulerExpressions({'unknown': 'x'}), isNull);
    });

    test('an interval of minutes is a rate, and each time of the day is a cron expression', () {
      expect(schedulerExpressions({'every': 60}), ['rate(1 minute)']);
      expect(schedulerExpressions({'every': 900}), ['rate(15 minutes)']);
      expect(
        schedulerExpressions({
          'at': ['09:00', '17:30'],
        }),
        ['cron(0 9 * * ? *)', 'cron(30 17 * * ? *)'],
      );
    });
  });

  group('layout', () {
    const endpoints = ['GetProduct', 'CreateProduct', 'ExportProducts'];

    test('with no declared functions, one function has each route', () {
      final problems = <String>[];
      expect(layout(const {}, endpoints, problems), {
        'app': {...endpoints},
      });
      expect(problems, isEmpty);
    });

    test("the function '*' gets each route that no other function has", () {
      final problems = <String>[];
      final functions = layout(
        const {
          'public': ['GetProduct'],
          'api': ['*'],
          'reports': ['ExportProducts'],
        },
        endpoints,
        problems,
      );
      expect(functions, {
        'public': {'GetProduct'},
        'api': {'CreateProduct'},
        'reports': {'ExportProducts'},
      });
      expect(problems, isEmpty);
    });

    test('an unknown endpoint, an endpoint in two functions and a route in no function are problems', () {
      final problems = <String>[];
      layout(
        const {
          'a': ['GetProduct', 'Nope'],
          'b': ['GetProduct', 'CreateProduct'],
        },
        endpoints,
        problems,
      );
      expect(problems, [
        'the function a names Nope, which is not an endpoint of the app',
        'the endpoint GetProduct is in the functions a and b',
        "the endpoint ExportProducts is in no function. Add it to a function, or give a function '*'",
      ]);
    });
  });

  group('lambda.functions in cadence.yaml', () {
    test('reads the functions', () {
      final config = parseCadenceConfig('$shop\nlambda:\n  functions:\n    public: [GetProduct]\n    api: "*"\n');
      expect(config.valueOrNull?.lambdaFunctions, {
        'public': ['GetProduct'],
        'api': ['*'],
      });
    });

    test('reports each problem', () {
      final config = parseCadenceConfig(
        '$shop\nlambda:\n  functions:\n    "1bad": [GetProduct]\n    a: "*"\n    b: "*"\n    c: 3\n  memory: 512\n',
      );
      expect(
        config,
        isFail(
          allOf(
            contains(hasIssue(code: 'cadence.invalid_format', pointer: '/body/lambda/functions/1bad')),
            contains(hasIssue(code: 'cadence.type_mismatch', pointer: '/body/lambda/functions/c')),
            contains(hasIssue(code: 'cadence.inconsistent', pointer: '/body/lambda/functions')),
            contains(hasIssue(code: 'cadence.unknown_field', pointer: '/body/lambda/memory')),
          ),
        ),
      );
    });
  });

  group('cadence infra export', () {
    late Directory dir;
    late StringBuffer out;
    late StringBuffer err;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cadence_cli_');
      out = StringBuffer();
      err = StringBuffer();
    });
    tearDown(() => dir.delete(recursive: true));

    Future<int> cli(String yaml, List<String> arguments) async {
      await File('${dir.path}/cadence.yaml').writeAsString(yaml);
      return runCli(arguments, directory: dir, out: out, err: err, runner: FakeAppRunner(Pass(infraResult)));
    }

    test('two versions of one route key give one route, and path versions give a route with the version', () async {
      final versions = {
        ...infraResult,
        'pathVersions': true,
        'routes': [
          _route('GetVersionV1', 'GET /formats/version', authentication: 'none'),
          _route('GetVersion', 'GET /formats/version'),
          _route('CreateProduct', 'POST /products'),
          _route('ExportProducts', 'GET /products/export'),
          _route('GetProduct', 'GET /products/{productId}', authentication: 'none'),
        ],
      };
      await File('${dir.path}/cadence.yaml').writeAsString(shop);
      final code = await runCli(
        const ['infra', 'export', '--format', 'json'],
        directory: dir,
        out: out,
        err: err,
        runner: FakeAppRunner(Pass(versions)),
      );
      expect(code, exitOk, reason: '$err');
      final export = jsonDecode(out.toString()) as Map<String, Object?>;
      final routes = ((export['functions']! as List).single as Map)['routes']! as List;
      final keys = [for (final route in routes.cast<Map<String, Object?>>()) route['routeKey']];
      expect(keys.toSet(), hasLength(keys.length));
      expect(keys, containsAll(['GET /formats/version', 'GET /{cadenceVersion}/formats/version']));
      final merged = routes.cast<Map<String, Object?>>().firstWhere((r) => r['routeKey'] == 'GET /formats/version');
      expect((merged['endpoint'], merged['authentication']), ('GetVersionV1', 'none'));
    });

    group('the JSON export of two functions', () {
      late Map<String, Object?> export;
      setUp(() async {
        const yaml = '$shop\nlambda:\n  functions:\n    public: [GetProduct]\n    api: "*"\n';
        expect(await cli(yaml, const ['infra', 'export', '--format', 'json']), exitOk);
        export = jsonDecode(out.toString()) as Map<String, Object?>;
      });

      test('writes the functions with their routes', () {
        expect(export['functions'], [
          {
            'name': 'public',
            'routes': [_route('GetProduct', 'GET /products/{productId}', authentication: 'none')],
          },
          {
            'name': 'api',
            'routes': [_route('CreateProduct', 'POST /products'), _route('ExportProducts', 'GET /products/export')],
          },
        ]);
      });

      test('an app with no socket endpoint has no WebSocket API', () {
        expect(export['webSocketApis'], isEmpty);
      });

      test('writes the queues', () {
        expect(export['queues'], [
          {'name': 'reports', 'concurrency': 2, 'visibilityTimeoutSeconds': 900, 'maxReceiveCount': 5},
        ]);
      });

      test('writes the schedules', () {
        expect(export['schedules'], [
          {
            'job': 'Nightly',
            'queue': 'reports',
            'zone': 'Australia/Brisbane',
            'expressions': ['cron(0 3 * * ? *)'],
            'declared': {'cron': '0 3 * * *', 'zone': 'Australia/Brisbane'},
          },
        ]);
      });
    });

    group('a socket endpoint', () {
      Future<int> socketCli(String yaml, List<Map<String, Object?>> sockets) async {
        await File('${dir.path}/cadence.yaml').writeAsString(yaml);
        final result = {
          ...infraResult,
          'routes': [...infraResult['routes']!, ...sockets],
        };
        return runCli(
          const ['infra', 'export', '--format', 'json'],
          directory: dir,
          out: out,
          err: err,
          runner: FakeAppRunner(Pass(result)),
        );
      }

      Map<String, Object?> socket(String endpoint, String path) => {
        ..._route(endpoint, 'GET $path'),
        'socket': true,
      };

      test('is a WebSocket API, with the function of each route, and not an HTTP route', () async {
        const yaml = '$shop\nlambda:\n  functions:\n    chat: [Chat]\n    api: "*"\n';
        expect(await socketCli(yaml, [socket('Chat', '/chat/{room}')]), exitOk);
        final export = jsonDecode(out.toString()) as Map<String, Object?>;
        expect(export['webSocketApis'], [
          {
            'endpoint': 'Chat',
            'routeSelectionExpression': r'$request.body.action',
            'routes': [
              {'routeKey': r'$connect', 'function': 'chat'},
              {'routeKey': r'$default', 'function': 'chat'},
              {'routeKey': r'$disconnect', 'function': 'chat'},
            ],
            'authentication': 'required',
            'queryParameters': ['room'],
            'environment': {'CADENCE_SOCKET_ENDPOINT': 'Chat'},
          },
        ]);
        final functions = (export['functions']! as List<Object?>).cast<Map<String, Object?>>();
        expect(functions.first, {'name': 'chat', 'routes': <Object?>[]});
      });

      test('two socket endpoints in one function give 1', () async {
        expect(await socketCli(shop, [socket('Chat', '/chat/{room}'), socket('News', '/news')]), exitProblem);
        expect(err.toString(), contains('the function app serves the socket endpoints Chat and News'));
      });
    });

    test('a layout that does not agree with the routes gives 1', () async {
      const yaml = '$shop\nlambda:\n  functions:\n    public: [GetProduct]\n';
      expect(await cli(yaml, const ['infra', 'export', '--format', 'json']), exitProblem);
      expect(err.toString(), contains('the endpoint CreateProduct is in no function'));
    });

    test('needs export and a known --format', () async {
      expect(await cli(shop, const ['infra']), exitUsage);
      expect(await cli(shop, const ['infra', 'export', '--format', 'pulumi']), exitUsage);
      expect(await cli(shop, const ['infra', 'export', '--format', 'json', 'more']), exitUsage);
    });

    test('exports the routes of the example shop', tags: 'e2e', () async {
      final service = shopDirectory.absolute;
      final config = (await loadCadenceConfig(directory: service)).valueOrNull!;
      final code = await infraExport(config, directory: service, runner: const DartAppRunner(), out: out, err: err);
      expect(err.toString(), isEmpty);
      expect(code, exitOk);
      final export = jsonDecode(out.toString()) as Map<String, Object?>;
      final functions = export['functions']! as List<Object?>;
      expect(functions, hasLength(1));
      final routes = (functions.single! as Map<String, Object?>)['routes']! as List<Object?>;
      expect(
        routes,
        contains(
          allOf(
            containsPair('endpoint', 'GetProduct'),
            containsPair('routeKey', 'GET /products/{productId}'),
          ),
        ),
      );
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
