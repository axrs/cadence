import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A server that stands in for the Management API. It records each request, and answers with the [status].
final class _Management {
  _Management._(this._server);

  static Future<_Management> start() async =>
      _Management._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0)).._listen();

  final HttpServer _server;
  final requests = <({String method, String path, String body, bool signed})>[];
  var status = 200;

  Uri get url => Uri.parse('http://127.0.0.1:${_server.port}/prod');

  void _listen() => _server.listen((request) async {
    requests.add((
      method: request.method,
      path: request.uri.path,
      body: await utf8.decodeStream(request),
      signed: request.headers.value('authorization')?.contains('/execute-api/aws4_request') ?? false,
    ));
    request.response.statusCode = status;
    await request.response.close();
  });

  Future<void> close() => _server.close(force: true);
}

const _keys = AwsCredentials(accessKeyId: 'AKIDEXAMPLE', secretAccessKey: 'secret');

final class _Line {
  const _Line(this.text);
  final String text;

  static const contract = Contract<_Line>(name: 'Line', schema: ObjectRule(_read), toData: _toData);

  static Checked<_Line> _read(ObjectReader f) {
    final text = f.required('text', const TextRule(minLength: 1));
    return f.build(() => _Line(text.value));
  }

  static Object? _toData(_Line line) => {'text': line.text};
}

const _lines = SocketMessages<_Line, _Line>(incoming: _Line.contract, outgoing: _Line.contract);

/// A job that sends a line to the connection of its input.
final class _NotifyHandler extends JobHandler<String> {
  const _NotifyHandler();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    ctx.effects.send(_lines, ConnectionId(job), const _Line('from a job'));
    return const Pass(JobOutcome.done());
  }
}

Object? _same(String value) => value;

const _notify = Job<String, Object?>(
  name: 'Notify',
  incoming: Contract<String>(name: 'ConnectionId', schema: TextRule(), toData: _same),
  create: _notifyHandler,
  work: WorkOptions(scope: .none),
);

JobHandler<String> _notifyHandler(Object? deps) => const _NotifyHandler();

void main() {
  late _Management management;
  late InMemoryConnectionStore store;
  late ApiGatewaySockets sockets;

  setUp(() async {
    management = await _Management.start();
    store = InMemoryConnectionStore();
    sockets = ApiGatewaySockets(
      signer: const SigV4(_keys, region: 'eu-west-1', service: 'execute-api'),
      endpoint: management.url,
      store: store,
    );
    await store.put(
      SocketConnection.of(const ConnectionId('Lb1='), endpoint: 'Chat', openedAt: DateTime.utc(2026)),
    );
  });

  tearDown(() => management.close());

  test('send posts the text to the connection, signed for execute-api', () async {
    expect(await sockets.send(const ConnectionId('Lb1='), '{"text":"hello"}'), isPass());
    final request = management.requests.single;
    expect(
      (request.method, request.path, request.body, request.signed),
      (
        'POST',
        '/prod/%40connections/Lb1%3D',
        '{"text":"hello"}',
        true,
      ),
    );
  });

  test('close deletes the connection', () async {
    management.status = 204;
    expect(await sockets.close(const ConnectionId('Lb1=')), isPass());
    expect(management.requests.single.method, 'DELETE');
  });

  test('a send to a gone connection removes it from the store, and gives not_found', () async {
    management.status = 410;
    final sent = await sockets.send(const ConnectionId('Lb1='), 'hello');
    expect(sent.issuesOrNull?.first.code, 'cadence.not_found');
    expect(store.connections, isEmpty);
  });

  test(
    'a 410 for a connection that opened just now keeps it, because API Gateway can still complete the open',
    () async {
      management.status = 410;
      final fresh = SocketConnection.of(
        const ConnectionId('New1='),
        endpoint: 'Chat',
        openedAt: DateTime.now().toUtc(),
      );
      await store.put(fresh);
      final sent = await sockets.send(fresh.id, 'hello');
      expect(sent.issuesOrNull?.first.code, 'cadence.not_found');
      expect(store.connections.map((connection) => connection.id), contains('New1='));
    },
  );

  test('a close of a gone connection removes it, and passes', () async {
    management.status = 410;
    expect(await sockets.close(const ConnectionId('Lb1=')), isPass());
    expect(store.connections, isEmpty);
  });

  test('another status is an upstream failure, and the connection stays', () async {
    management.status = 500;
    final sent = await sockets.send(const ConnectionId('Lb1='), 'hello');
    expect(sent.issuesOrNull?.first.code, 'cadence.upstream_failed');
    expect(store.connections, hasLength(1));
  });

  test('a job sends a message with PostToConnection after the commit', () async {
    final built = App.build<Object?, Object?>(
      routes: const [],
      root: null,
      work: FakeUnitOfWork<Object?>(),
      effects: EffectHandling(outbox: (_) => FakeOutboxStore()),
      jobs: Jobs(registry: JobRegistry([_notify]), store: (_) => FakeJobStore()),
      sockets: Sockets(store: store, sender: sockets),
    );
    final app = built.valueOrNull!;
    final now = DateTime.utc(2026);
    final attempt = await JobRunner.of(app).attempt(
      QueuedJob(jobId: const JobId('job_1'), name: 'Notify', input: 'Lb1=', enqueuedAt: now, dueAt: now),
    );
    expect(attempt.passed, isTrue);
    expect(management.requests.single.body, '{"text":"from a job"}');
  });

  group('fromEnvironment', () {
    const keys = {'AWS_ACCESS_KEY_ID': 'AKID', 'AWS_SECRET_ACCESS_KEY': 'secret', 'AWS_REGION': 'eu-west-1'};

    test('reads the callback URL from the variable', () {
      final made = ApiGatewaySockets.fromEnvironment(
        environment: {...keys, ApiGatewaySockets.variable: 'https://abc.execute-api.eu-west-1.amazonaws.com/prod'},
      );
      expect(made.valueOrNull?.endpoint.path, '/prod');
    });

    test('with no callback URL, gives the variable as an issue', () {
      final issues = ApiGatewaySockets.fromEnvironment(environment: keys).issuesOrNull;
      expect(issues?.first.at.pointer, '/environment/${ApiGatewaySockets.variable}');
    });
  });
}
