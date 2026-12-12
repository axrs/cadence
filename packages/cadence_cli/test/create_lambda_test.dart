@Tags(['e2e'])
library;

import 'dart:io';

import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:test/test.dart';

import 'support/new_project.dart';
import 'support/test_pub_cache.dart';

void main() {
  testNewProject('lambda', infra: 'terraform', more: _expectLambda);
}

Future<void> _expectLambda(String service) async {
  expect(File('$service/bin/bootstrap.dart').existsSync(), isTrue);
  expect(File('$service/bin/server.dart').existsSync(), isFalse);
  expect(File('$service/infra/cadence.infra.json').existsSync(), isTrue);
  expect(File('$service/infra/cadence_infra.tf').existsSync(), isTrue);
  // Compile the bootstrap only if CADENCE_BOOTSTRAP is 1. The compile takes the most time of the test.
  if (!compileBootstrap) return;
  final binary = '$service/build/bootstrap${Platform.isWindows ? '.exe' : ''}';
  await Directory('$service/build').create();
  final compiled = await projectStep(service, ['compile', 'exe', 'bin/bootstrap.dart', '-o', binary]);
  expect(compiled.valueOrNull?.$1, 0, reason: compiled.valueOrNull?.$2 ?? '');
  final api = FakeRuntimeApiServer();
  final started = await api.start();
  expect(started.isPass, isTrue);
  final process = await Process.start(binary, const [], environment: {'AWS_LAMBDA_RUNTIME_API': api.api!});
  addTearDown(() async {
    process.kill();
    await api.stop();
  });
  final id = api.enqueue({
    'version': '2.0',
    'routeKey': r'$default',
    'rawPath': '/notes/nte_1',
    'rawQueryString': '',
    'headers': {'accept': 'application/json', 'host': 'api.example.com'},
    'requestContext': {
      'http': {'method': 'GET', 'path': '/notes/nte_1', 'protocol': 'HTTP/1.1', 'sourceIp': '203.0.113.7'},
      'requestId': 'req-1',
      'routeKey': r'$default',
      'stage': r'$default',
    },
    'isBase64Encoded': false,
  });
  final answered = (await api.result(id)).valueOrNull;
  expect(answered?.payload, isA<Map<String, Object?>>().having((p) => p['statusCode'], 'statusCode', 200));
}
