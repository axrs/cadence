import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart' hide Invocation;
import 'package:test/test.dart';

import 'api_gateway_v2_format_test.dart' show readNothing, v2Event;
import 'lambda_runtime_test.dart' show ScriptedClient;

Object? nameToData(String name) => name;

const outgoingName = Contract<String>(name: 'OutgoingName', schema: TextRule(), toData: nameToData);

/// Streams two names.
final class NamesHandler extends ActionHandler<Map<String, Object?>> {
  NamesHandler(Object? _);

  @override
  Future<Reply> handle(Map<String, Object?> incoming, RequestContext ctx) async =>
      Reply.ok(StreamedPayload(outgoingName, Stream.fromIterable([const Pass('ann'), const Pass('bo')])));
}

App<Object?, Object?> namesApp() => App.build<Object?, Object?>(
  routes: [
    const Route<Object?, Object?>.of(
      Endpoint<Map<String, Object?>>(
        name: 'StreamNames',
        method: HttpMethod.get,
        path: '/names',
        incoming: RequestContract<Map<String, Object?>>(name: 'IncomingNames', read: readNothing),
        authentication: .none,
        responses: {200: ResponseSpec.stream(outgoingName)},
      ),
      NamesHandler.new,
    ),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'a test of the buffered streams'),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

/// A sink of `stderr` that keeps each line.
final class LinesSink implements Stdout {
  final lines = <String>[];

  @override
  void writeln([Object? object = '']) => lines.add('$object');

  @override
  // The method of `Object` has this type.
  // ignore: avoid-dynamic
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  test('describeOnLambda warns for each streaming route that a buffered integration buffers', () {
    final buffered = describeOnLambda(namesApp());
    final warning = buffered.warnings.single;
    expect(warning.code, 'cadence.inconsistent');
    expect(warning.severity, Severity.warning);
    expect(warning.at.pointer, '/routes/StreamNames');
    expect(buffered.toString(), contains('Streaming routes:\n  GET /names'));
    expect(describeOnLambda(namesApp(), invokeMode: .responseStream).warnings, isEmpty);
  });

  test('a buffered serve writes the warnings to stderr after init, and a streaming serve does not', () async {
    final errors = LinesSink();
    await IOOverrides.runZoned(() async {
      await LambdaRuntime(ScriptedClient(const [])).serve(init: () => Pass(namesApp()));
      await LambdaRuntime(
        ScriptedClient(const []),
      ).serve(init: () => Pass(namesApp()), invokeMode: .responseStream);
    }, stderr: () => errors);
    expect(
      errors.lines,
      orderedEquals([
        startsWith('cadence warning cadence.inconsistent /routes/StreamNames: StreamNames: GET /names streams'),
      ]),
    );
  });

  test('a buffered serve still answers the stream, read into memory', () async {
    final client = ScriptedClient([v2Event(path: '/names', query: '')]);
    await IOOverrides.runZoned(
      () => LambdaRuntime(client).serve(init: () => Pass(namesApp())),
      stderr: LinesSink.new,
    );
    expect(client.log[1], startsWith('respond: inv_1 {statusCode: 200'));
  });
}
