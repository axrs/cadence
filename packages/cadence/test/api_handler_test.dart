import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

const getOrder = Endpoint<String>(
  name: 'GetOrder',
  method: HttpMethod.get,
  path: '/orders/:id',
  incoming: RequestContract<String>(name: 'Incoming', read: readNothing),
  authentication: .required,
  responses: {},
);

/// A handler with gates: only the owner `usr_1` passes, and the order `unpaid` needs a payment.
final class GetOrderHandler extends ActionHandler<String> {
  const GetOrderHandler();

  @override
  Checked<void> ensureAuthorized(String incoming, RequestContext ctx) =>
      ctx.identity?.subject == 'usr_1' ? .ok : Fail(Issues.single(const NotFound('order')));

  @override
  Checked<void> ensurePaid(String incoming, RequestContext ctx) =>
      incoming == 'unpaid' ? Fail(Issues.single(const PaymentRequired(plan: 'pro'))) : .ok;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    ctx.note('order.read', incoming);
    return const Reply.noContent();
  }
}

/// A handler that keeps the default gates.
final class OpenHandler extends ActionHandler<String> {
  const OpenHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

final class Customer {
  const Customer(this.name);

  final String name;
}

RequestContext context({Identity? identity, TraceRecorder? trace}) =>
    RequestContext(requestId: const RequestId('req_1'), endpoint: getOrder, identity: identity, trace: trace);

const owner = Identity(subject: 'usr_1', issuer: 'test', kind: .user, user: Customer('Ada'));

void main() {
  group('ApiHandler', () {
    test('the default gates pass', () async {
      const ApiHandler<String> handler = OpenHandler();
      expect(await handler.ensureAuthorized('o_1', context()), isA<Pass<void>>());
      expect(await handler.ensurePaid('o_1', context()), isA<Pass<void>>());
    });

    test('a handler overrides the gates, and a unit test calls them directly', () async {
      const ApiHandler<String> handler = GetOrderHandler();
      expect(await handler.ensureAuthorized('o_1', context(identity: owner)), isA<Pass<void>>());
      expect((await handler.ensureAuthorized('o_1', context())).issuesOrNull!.single.status, 404);
      expect((await handler.ensurePaid('unpaid', context(identity: owner))).issuesOrNull!.single.status, 402);
    });

    test('the engine can examine each kind of handler with a switch', () {
      String kind(ApiHandler<String> handler) => switch (handler) {
        ActionHandler<String>() => 'action',
        ResourceHandler<Object?, Object?>() => 'resource',
        SocketHandler<Object?, Object?, Object?>() => 'socket',
      };
      expect(kind(const GetOrderHandler()), 'action');
    });

    test('a route factory makes the handler from the dependencies', () {
      final route = Route<String, String>.of(getOrder, (deps) => const GetOrderHandler());
      expect(route.create('deps'), isA<GetOrderHandler>());
    });
  });

  group('RequestContext', () {
    test('has the request id, the endpoint, the identity and the headers', () {
      final ctx = RequestContext(
        requestId: const RequestId('req_1'),
        endpoint: getOrder,
        identity: owner,
        deadline: DateTime.utc(2026, 12, 7, 10),
        headers: Headers.of({'x-a': '1'}),
      );
      expect((ctx.requestId, ctx.endpoint.name, ctx.identity?.subject), ('req_1', 'GetOrder', 'usr_1'));
      expect((ctx.deadline, ctx.headers.first('x-a')), (DateTime.utc(2026, 12, 7, 10), '1'));
      expect(ctx.toString(), 'RequestContext(req_1, GetOrder)');
    });

    test('userAs gives the user of the identity', () {
      expect(context(identity: owner).userAs<Customer>().valueOrNull?.name, 'Ada');
    });

    test('userAs with no identity gives AuthenticationRequired', () {
      final issue = context().userAs<Customer>().issuesOrNull!.single;
      expect((issue.code, issue.status), ('cadence.authentication_required', 401));
    });

    test('note records in the trace, and does nothing with no trace', () async {
      final trace = TraceRecorder(requestId: const RequestId('req_1'));
      await const GetOrderHandler().handle('o_1', context(identity: owner, trace: trace));
      final notes = trace.finish(status: 204, terminalNode: .handle).steps.whereType<NoteRecorded>();
      expect(notes.map((note) => (note.key, note.value)), [('order.read', 'o_1')]);
      expect(() => context().note('x', 1), returnsNormally);
    });
  });
}
