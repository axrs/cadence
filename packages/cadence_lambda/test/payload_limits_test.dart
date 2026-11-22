import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda/src/payload_limits.dart' show bodyLimitWarnings;
import 'package:test/test.dart';

import 'api_gateway_v2_format_test.dart' show readNothing;
import 'buffered_streams_test.dart' show LinesSink, NamesHandler, outgoingName;
import 'lambda_runtime_test.dart' show ScriptedClient;

Endpoint<Map<String, Object?>> endpoint(String name, String path, {int? maxBodyBytes}) => Endpoint(
  name: name,
  method: HttpMethod.get,
  path: path,
  incoming: RequestContract<Map<String, Object?>>(name: 'Incoming$name', read: readNothing),
  authentication: .none,
  responses: {200: const ResponseSpec.of(outgoingName)},
  maxBodyBytes: maxBodyBytes,
);

App<Object?, Object?> appWith({int? large, int bodyBytes = 1024 * 1024}) => App.build<Object?, Object?>(
  routes: [
    Route<Object?, Object?>.of(endpoint('Small', '/small', maxBodyBytes: 1024), NamesHandler.new),
    Route<Object?, Object?>.of(endpoint('Large', '/large', maxBodyBytes: large), NamesHandler.new),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'a test of the body limits'),
  security: SecurityPolicy.strict(limits: RequestLimits.standard(bodyBytes: bodyBytes)),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

void main() {
  test('the limit is 6 MB less a third for base64', () {
    expect(lambdaBodyLimit, 4718592);
  });

  test('a limit at the Lambda payload or less gives no warning', () {
    expect(bodyLimitWarnings(appWith(large: lambdaBodyLimit, bodyBytes: lambdaBodyLimit)), isEmpty);
  });

  test('a larger limit of an endpoint and of the app each give one warning', () {
    final warnings = bodyLimitWarnings(appWith(large: 5 * 1024 * 1024, bodyBytes: 8 * 1024 * 1024));
    expect(
      [for (final warning in warnings) (warning.code, warning.severity, warning.at.pointer)],
      [
        ('cadence.inconsistent', Severity.warning, '/settings/security'),
        ('cadence.inconsistent', Severity.warning, '/routes/Large'),
      ],
    );
    expect((warnings.last.hint! as Because).reason, contains('Set maxBodyBytes to 4718592 or less'));
  });

  test('describeOnLambda and serve give the warning in each invoke mode', () async {
    final app = appWith(large: 5 * 1024 * 1024);
    expect(describeOnLambda(app, invokeMode: .responseStream).warnings, hasLength(1));
    final errors = LinesSink();
    await IOOverrides.runZoned(
      () => LambdaRuntime(ScriptedClient(const [])).serve(init: () => Pass(app), invokeMode: .responseStream),
      stderr: () => errors,
    );
    expect(
      errors.lines,
      orderedEquals([startsWith('cadence warning cadence.inconsistent /routes/Large: Large: GET /large accepts')]),
    );
  });
}
