import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/memory_work.dart';

/// The answer and the note of the policy of the settle step in [trace].
(Answer?, Object?) settled(DecisionTrace trace) => (
  trace.steps.whereType<NodeVisited>().where((step) => step.node == Node.settle).firstOrNull?.answer,
  trace.steps.whereType<NoteRecorded>().where((step) => step.key == 'settle.policy').firstOrNull?.value,
);

void main() {
  late Root root;
  setUp(() => root = Root());

  group('the default policy, Commit.statusBelow(400)', () {
    test('a 204 commits', () async {
      final handled = await appWith(root).handle(get('/notes/n1'));
      expect(handled.response.status, 204);
      expect(root.log, ['intercept', 'begin#1', 'handle on tx#1', 'commit#1']);
      expect(settled(handled.trace), (Answer.yes, 'app'));
      expect(handled.trace.terminalNode, Node.toContent);
    });

    test('a 404 of the handler rolls back', () async {
      final handled = await appWith(root).handle(get('/notes/nmissing'));
      expect(handled.response.status, 404);
      expect(root.log.last, 'rollback#1');
      expect(settled(handled.trace), (Answer.no, 'app'));
    });

    test('a 400 of the parse rolls back', () async {
      final handled = await appWith(root).handle(get('/notes/x1'));
      expect((handled.response.status, root.log.last), (400, 'rollback#1'));
    });
  });

  test('the policy of the app gets the settlement', () async {
    final settlements = <Settlement>[];
    final app = appWith(
      root,
      commitWhen: (settlement) {
        settlements.add(settlement);
        return true;
      },
    );
    await app.handle(get('/notes/n1'));
    await app.handle(get('/notes/nmissing'));
    await app.handle(get('/notes/x1'));
    expect([for (final s in settlements) s.status], [204, 404, 400]);
    expect([for (final s in settlements) s.endpoint.name], everyElement('GetNote'));
    expect(settlements[0].issues, isNull);
    expect(settlements[1].issues!.single.kind, isA<NotFound>());
    expect(settlements[2].issues!.single.code, 'cadence.invalid_format');
    expect(settlements[0].context?.requestId, 'req_1');
    expect(settlements[2].context, isNull, reason: 'the parse failed before the engine made the context');
    expect(root.log.where((line) => line.startsWith('commit')), hasLength(3));
  });

  test('the policy of a route replaces the policy of the app', () async {
    final app = appWith(root, commitWhen: (_) => false, routeCommitWhen: Commit.always());
    final handled = await app.handle(get('/notes/nmissing'));
    expect(handled.response.status, 404);
    expect(root.log.last, 'commit#1');
    expect(settled(handled.trace), (Answer.yes, 'route'));
  });

  test('a failed commit gives a 500 at settle, and the response of the handler is discarded', () async {
    root.failCommit = true;
    final handled = await appWith(root).handle(get('/notes/n1'));
    expect(handled.response.status, 500);
    expect(handled.trace.terminalNode, Node.settle);
    expect(settled(handled.trace).$1, Answer.fail);
    expect(root.log, ['intercept', 'begin#1', 'handle on tx#1', 'commit#1']);
    final work = [for (final step in handled.trace.steps.whereType<WorkEvent>()) (step.kind, step.issues != null)];
    expect(work, [(WorkEventKind.begin, false), (WorkEventKind.commit, true)]);
  });

  test('a policy that throws rolls back, and the safety net gives 500', () async {
    final handled = await appWith(root, commitWhen: (_) => throw StateError('broken policy')).handle(get('/notes/n1'));
    expect(handled.response.status, 500);
    expect(handled.trace.terminalNode, Node.safetyNet);
    expect(root.log.last, 'rollback#1');
  });

  test('an app with no unit of work has no settle step', () async {
    final app = App.build<Object?, Object?>(
      routes: [
        Route.of(
          const Endpoint<String>(
            name: 'GetNote',
            method: HttpMethod.get,
            path: '/notes/:id',
            incoming: RequestContract<String>(name: 'IncomingGetNote', read: readId),
            authentication: Authentication.none,
            responses: {},
          ),
          (_) => throw UnimplementedError(),
        ),
      ],
      root: null,
      observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
    ).valueOrNull!;
    final handled = await app.handle(get('/notes/x1'));
    expect(settled(handled.trace), (null, null));
  });
}
