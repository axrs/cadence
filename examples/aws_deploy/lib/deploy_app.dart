/// The app of the deploy test of the templates of `cadence infra export`.
///
/// The app has one part for each part of the templates:
///
/// - `GET /hello`: a route of the HTTP API.
/// - `GET /chat`: a socket of the WebSocket API. The connections are in the DynamoDB table of the template.
/// - The job `Broadcast`: the jobs function runs it from the SQS queue, and it sends a line to a socket.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';

/// One line of text, in a response, a message or the input of a job.
final class Line {
  /// Makes the line.
  const Line(this.text);

  /// The text.
  final String text;

  /// The contract of a line: `{"text": "..."}`.
  static const contract = Contract<Line>(name: 'Line', schema: ObjectRule(_read), toData: _toData);

  static Checked<Line> _read(ObjectReader f) {
    final text = f.required('text', const TextRule(minLength: 1));
    return f.build(() => Line(text.value));
  }

  static Object? _toData(Line line) => {'text': line.text};
}

/// The input of the job `Broadcast`: the connection and the text to send.
final class BroadcastInput {
  /// Makes the input.
  const BroadcastInput(this.connection, this.text);

  /// The id of the connection that gets the line.
  final String connection;

  /// The text of the line.
  final String text;

  /// The contract of the input: `{"connection": "...", "text": "..."}`.
  static const contract = Contract<BroadcastInput>(name: 'BroadcastInput', schema: ObjectRule(_read), toData: _toData);

  static Checked<BroadcastInput> _read(ObjectReader f) {
    final connection = f.required('connection', const TextRule(minLength: 1));
    final text = f.required('text', const TextRule(minLength: 1));
    return f.build(() => BroadcastInput(connection.value, text.value));
  }

  static Object? _toData(BroadcastInput input) => {'connection': input.connection, 'text': input.text};
}

/// The messages of the socket: a line in, a line out.
const lines = SocketMessages<Line, Line>(incoming: Line.contract, outgoing: Line.contract);

Checked<void> _readNothing(RequestReader r) => r.build(() {});

/// `GET /hello`: gives a line.
const hello = Endpoint<void>.get(
  '/hello',
  name: 'Hello',
  incoming: RequestContract(name: 'IncomingHello', read: _readNothing),
  authentication: .none,
  responses: {200: ResponseSpec.of(Line.contract)},
);

/// `GET /chat`: the socket. Each line comes back with the id of the connection.
const chat = Endpoint<void>.socket(
  '/chat',
  name: 'Chat',
  incoming: RequestContract(name: 'IncomingChat', read: _readNothing),
  messages: lines,
  authentication: .none,
);

/// The job that sends a line to the connection of its input.
const broadcast = Job<BroadcastInput, DeployRoot>(
  name: 'Broadcast',
  incoming: BroadcastInput.contract,
  create: _broadcastHandler,
  work: WorkOptions(scope: .none),
);

Future<Reply> _hello(void incoming, RequestContext ctx, Object? deps) async =>
    Reply.ok(Line.contract.of(const Line('hello from lambda')));

/// Answers each line with the id of the connection, so that the test can give the id to the job.
final class _ChatHandler extends SocketHandler<void, Line, Line> {
  const _ChatHandler();

  @override
  Future<Checked<Map<String, Object?>>> onOpen(void incoming, RequestContext ctx) async => const Pass({});

  @override
  Future<Checked<void>> onMessage(Line message, SocketContext ctx) async {
    ctx.effects.send(lines, ctx.connectionId, Line('${ctx.connectionId.value} ${message.text}'));
    return Checked.ok;
  }
}

final class _BroadcastHandler extends JobHandler<BroadcastInput> {
  const _BroadcastHandler();

  @override
  Future<Checked<JobOutcome>> run(BroadcastInput job, JobContext ctx) async {
    ctx.effects.send(lines, ConnectionId(job.connection), Line(job.text));
    return const Pass(JobOutcome.done());
  }
}

JobHandler<BroadcastInput> _broadcastHandler(DeployRoot deps) => const _BroadcastHandler();

/// The root of the app: the sockets.
typedef DeployRoot = ({Sockets sockets});

/// Gives the root of the tooling: the sockets in memory. `cadence infra export` needs no AWS account.
DeployRoot toolingRoot() => (sockets: Sockets(store: InMemoryConnectionStore(), sender: LocalSockets()));

/// Gives the root on AWS Lambda from the [environment] that the templates set.
///
/// The connections are in the table of `CADENCE_CONNECTIONS_TABLE`. The messages go to the callback URL of
/// `AWS_ENDPOINT_URL_APIGATEWAYMANAGEMENTAPI`.
Checked<DeployRoot> lambdaRoot(Map<String, String> environment) =>
    DynamoDbClient.fromEnvironment(environment: environment).andThen((client) {
      final table = environment['CADENCE_CONNECTIONS_TABLE'] ?? 'cadence_connections';
      final store = DynamoConnectionStore(client: client, table: table);
      return ApiGatewaySockets.fromEnvironment(
        store: store,
        environment: environment,
      ).map((sender) => (sockets: Sockets(store: store, sender: sender)));
    });

/// Builds the app with the [root]. The command `cadence` gives an [auth]; the app has no authentication.
Checked<App<DeployRoot, DeployRoot>> buildDeployApp(DeployRoot root, {Authenticator<DeployRoot>? auth}) =>
    App.build<DeployRoot, DeployRoot>(
      routes: [
        const Route<void, DeployRoot>.handle(hello, _hello),
        Route<void, DeployRoot>.of(chat, (deps) => const _ChatHandler()),
      ],
      root: root,
      work: FakeUnitOfWork<DeployRoot>(),
      effects: EffectHandling(outbox: (_) => FakeOutboxStore()),
      jobs: Jobs(registry: JobRegistry([broadcast]), store: (_) => FakeJobStore()),
      sockets: root.sockets,
    );
