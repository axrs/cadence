import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// A clock for tests. Each call gives a time 10 microseconds later.
Duration Function() ticking() {
  var now = Duration.zero;
  return () => now += const Duration(microseconds: 10);
}

TraceRecorder recorder({int maxSteps = 500}) => TraceRecorder(
  requestId: const RequestId('req_1'),
  traceId: 'trace_1',
  startedAt: DateTime.utc(2026, 12, 7, 9),
  clock: ticking(),
  maxSteps: maxSteps,
);

void main() {
  group('Node', () {
    test('wire names are unique', () {
      final names = Node.values.map((n) => n.wireName).toList();
      expect(names.toSet(), hasLength(names.length));
    });

    test('wire names are in snake case', () {
      expect(Node.values.map((n) => n.wireName), everyElement(matches(RegExp(r'^[a-z]+(_[a-z]+)*$'))));
    });

    test('the nodes of each phase follow the order of the diagram', () {
      final phases = Node.values.where((n) => n != .safetyNet).map((n) => n.phase.index).toList();
      final sorted = [...phases]..sort();
      expect(phases, sorted);
    });

    test('is_forbidden comes before is_paid', () {
      expect(Node.isForbidden.index, lessThan(Node.isPaid.index));
    });
  });

  group('TraceRecorder', () {
    test('records the steps in order with their time', () {
      final rec = recorder()
        ..visit(.isServiceAvailable, .yes)
        ..note('tenant', 't_42')
        ..visit(.isForbidden, .fail, took: const Duration(microseconds: 3));
      final trace = rec.finish(status: 403, terminalNode: .isForbidden, endpoint: 'CreateRefund');
      expect(trace.steps.map((s) => s.at.inMicroseconds), [10, 20, 30]);
      expect(trace.steps[0], isA<NodeVisited>().having((s) => s.node, 'node', Node.isServiceAvailable));
      expect(trace.steps[1], isA<NoteRecorded>().having((s) => s.value, 'value', 't_42'));
    });

    test('finish gives the duration, the status, the terminal node and the endpoint', () {
      final trace = (recorder()..visit(.isForbidden, .fail)).finish(
        status: 403,
        terminalNode: .isForbidden,
        endpoint: 'CreateRefund',
      );
      expect(trace.duration.inMicroseconds, 20);
      expect((trace.status, trace.terminalNode, trace.endpoint), (403, Node.isForbidden, 'CreateRefund'));
    });

    test('keeps a maximum of maxSteps steps and counts the others', () {
      final rec = recorder(maxSteps: 2)
        ..note('n', 0)
        ..note('n', 1)
        ..note('n', 2)
        ..note('n', 3)
        ..note('n', 4);
      final trace = rec.finish(status: 200, terminalNode: .toContent);
      expect(trace.steps, hasLength(2));
      expect(trace.droppedSteps, 3);
      expect(trace.truncated, isTrue);
    });

    test('the steps of a trace cannot be changed', () {
      final trace = recorder().finish(status: 200, terminalNode: .toContent);
      expect(trace.truncated, isFalse);
      expect(() => trace.steps.add(const NoteRecorded(.zero, 'x', 1)), throwsUnsupportedError);
    });

    test('a later step does not change a finished trace', () {
      final rec = recorder()..note('a', 1);
      final trace = rec.finish(status: 200, terminalNode: .toContent);
      rec.note('b', 2);
      expect(trace.steps, hasLength(1));
    });

    test('the default clock measures real time', () {
      final rec = TraceRecorder(requestId: const RequestId('r'));
      expect(rec.elapsed, greaterThanOrEqualTo(Duration.zero));
      expect(rec.startedAt.isUtc, isTrue);
    });
  });

  group('toData', () {
    test('gives the trace as Data', () {
      final rec = recorder()
        ..visit(.isAuthorized, .pass)
        ..visit(.fromContent, .fail, issues: Issues.single(const Required(), at: IssuePath.body / 'name'))
        ..note('when', DateTime.utc(2026));
      final data = rec.finish(status: 400, terminalNode: .fromContent, routeTemplate: '/products/{productId}').toData();
      expect(Data.isData(data), isTrue);
      expect(
        Data.debug(data),
        '{"duration": 40, "requestId": "req_1", "routeTemplate": "/products/{productId}", '
        '"startedAt": timestamp(2026-12-07T09:00:00.000Z), "status": 400, '
        '"steps": [{"answer": "pass", "at": 10, "node": "is_authorized", "phase": "request", "took": 0, "type": "node"}, '
        '{"answer": "fail", "at": 20, "issues": [{"code": "cadence.required", "pointer": "/body/name", "source": "body"}], '
        '"node": "from_content", "phase": "request", "took": 0, "type": "node"}, '
        '{"at": 30, "key": "when", "type": "note", "value": "<not data: DateTime>"}], '
        '"terminalNode": "from_content", "traceId": "trace_1"}',
      );
    });

    test('keeps internal issues in full, because a trace is not a response', () {
      final rec = recorder()..visit(.safetyNet, .fail, issues: Issues.single(const WorkClosed()));
      final steps = rec.finish(status: 500, terminalNode: .safetyNet).toData()['steps']! as List<Object?>;
      expect(Data.debug(steps), contains('cadence.work_closed'));
    });

    test('shows the dropped steps only when there are some', () {
      final rec = recorder(maxSteps: 0)..note('a', 1);
      expect(rec.finish(status: 200, terminalNode: .toContent).toData()['droppedSteps'], 1);
      expect(recorder().finish(status: 200, terminalNode: .toContent).toData(), isNot(contains('droppedSteps')));
    });
  });
}
