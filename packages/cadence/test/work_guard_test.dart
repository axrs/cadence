import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/memory_work.dart';

/// The log lines of a refused call, as maps.
List<Map<String, Object?>> refusals(List<String> logs) => [
  for (final line in logs)
    if (jsonDecode(line) case final Map<String, Object?> entry when entry['message'].toString().contains('store used'))
      entry,
];

void main() {
  late Root root;
  late List<String> logs;
  late App<Root, Deps> app;
  setUp(() {
    root = Root();
    logs = [];
    app = appWith(root, logs: logs);
  });

  test('a store call in the open work of its request passes', () async {
    final handled = await app.handle(get('/notes/nsave'));
    expect(handled.response.status, 204);
    expect(root.log, contains('save note on tx#1'));
    expect(refusals(logs), isEmpty);
  });

  test('a store call after the work closed gives WorkClosed, and goes to the log', () async {
    final handled = await app.handle(get('/notes/nleak'));
    expect(handled.response.status, 204);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(root.late.single.issuesOrNull!.single.kind, isA<WorkClosed>());
    expect(root.log, isNot(contains('save late on tx#1')));
    expect(refusals(logs).single, allOf(containsPair('issue', 'cadence.work_closed'), containsPair('workId', 'req_1')));
  });

  test('a store of one request, called from a different request, gives WorkMismatch', () async {
    await app.handle(get('/notes/ncapture', 'req_1'));
    final handled = await app.handle(get('/notes/nreuse', 'req_2'));
    expect(handled.response.status, 500);
    final atHandle = handled.trace.steps.whereType<NodeVisited>().where((step) => step.node == Node.handle);
    expect(atHandle.single.issues!.single.kind, isA<WorkMismatch>());
    expect(
      refusals(logs).single,
      allOf(
        containsPair('issue', 'cadence.work_mismatch'),
        containsPair('workId', 'req_1'),
        containsPair('requestId', 'req_2'),
      ),
    );
  });

  group('Work.current and Work.checkFor', () {
    late Work<Deps> work;
    setUp(() async => work = (await memoryWork(root).begin(root, requestId: 'req_9')).valueOrNull!);

    test('the zone of runIn holds the work', () {
      expect(Work.current, isNull);
      expect(Work.runIn(work, () => Work.current), same(work));
    });

    test('an open work accepts a call in its zone and outside of all zones', () {
      expect(Work.runIn(work, work.check), isA<Pass<void>>());
      expect(work.check(), isA<Pass<void>>());
    });

    test('a refusal goes to the onRefused function of the zone', () async {
      final other = (await memoryWork(root).begin(root, requestId: 'req_10')).valueOrNull!;
      final refused = <(String, IssueKind)>[];
      final result = Work.runIn(other, work.check, onRefused: (work, refusal) => refused.add((work.id, refusal)));
      expect(result.issuesOrNull!.single.kind, isA<WorkMismatch>());
      expect(refused, [('req_9', const WorkMismatch())]);
    });

    test('a closed work refuses each call, also in its own zone', () async {
      await work.commit();
      expect(work.check().issuesOrNull!.single.kind, isA<WorkClosed>());
      expect(Work.runIn(work, work.check).issuesOrNull!.single.kind, isA<WorkClosed>());
    });
  });
}
