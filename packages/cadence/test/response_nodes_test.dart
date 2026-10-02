import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

/// An action handler that gives the [reply].
final class ReplyHandler extends ActionHandler<String> {
  const ReplyHandler(this.reply);

  final Reply reply;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => reply;
}

Future<Handled> send(Reply reply) {
  final app = App.build<String, String>(
    routes: [
      Route<String, String>.of(
        const Endpoint<String>(
          name: 'CreateReport',
          method: HttpMethod.post,
          path: '/reports',
          incoming: RequestContract<String>(name: 'Incoming', read: readNothing),
          authentication: Authentication.none,
          idempotency: Idempotency.notApplicable(reason: 'the test has no store'),
          responses: {},
        ),
        (deps) => ReplyHandler(reply),
      ),
    ],
    root: 'root',
    work: const UnitOfWork.none(reason: 'no store'),
  ).valueOrNull!;
  return app.handle(
    RawRequest(
      method: HttpMethod.post,
      uri: Uri.parse('/reports'),
      headers: const Headers.empty(),
      body: RequestBody.empty(),
      meta: const RequestMeta(requestId: 'req_1', source: 'test'),
    ),
  );
}

/// The visited nodes of the RESPONSE phase in [trace], each with its answer.
List<String> responseNodes(DecisionTrace trace) => [
  for (final step in trace.steps)
    if (step case NodeVisited(:final node, :final answer) when node.phase == Phase.response)
      '${node.wireName}:${answer.name}',
];

void main() {
  final location = Uri.parse('/reports/rpt_1');

  for (final (name, reply, status, nodes, terminal) in [
    (
      'a 202 stops at is_done',
      Reply.accepted(monitor: location),
      202,
      ['is_done:no', 'to_content:pass'],
      Node.isDone,
    ),
    (
      'a 303 stops at see_other',
      Reply.seeOther(location),
      303,
      ['is_done:yes', 'see_other:yes', 'to_content:pass'],
      Node.seeOther,
    ),
    (
      'a 300 stops at has_multiple_choices',
      const Reply.multipleChoices(Payload.empty),
      300,
      ['is_done:yes', 'see_other:no', 'has_multiple_choices:yes', 'to_content:pass'],
      Node.hasMultipleChoices,
    ),
    (
      'a 201 goes through each node to to_content',
      Reply.created(Payload.empty, location: location),
      201,
      ['is_done:yes', 'see_other:no', 'has_multiple_choices:no', 'to_content:pass'],
      Node.toContent,
    ),
  ]) {
    test(name, () async {
      final handled = await send(reply);
      expect(handled.response.status, status);
      expect(responseNodes(handled.trace), nodes);
      expect((handled.trace.terminalNode, handled.trace.status), (terminal, status));
    });
  }

  test('a rejected reply visits no node of the RESPONSE phase', () async {
    final handled = await send(Reply.fail(const NotFound('report')));
    expect(handled.response.status, 404);
    expect(responseNodes(handled.trace), isEmpty);
  });
}
