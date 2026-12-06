import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

DecisionTrace _trace(String requestId, {int status = 200, List<TraceStep> steps = const []}) => DecisionTrace(
  requestId: RequestId(requestId),
  startedAt: DateTime.utc(2026, 12, 8, 12),
  duration: const Duration(milliseconds: 3),
  status: status,
  terminalNode: .isServiceAvailable,
  steps: steps,
);

StoredTrace _stored(String requestId, {int status = 200}) =>
    StoredTrace.of(_trace(requestId, status: status)).valueOrNull!;

/// The request ids of the recent traces of the [store].
Future<List<String>> _recentIds(TraceStore store) async =>
    (await store.recent()).valueOrNull!.map((trace) => trace.requestId).toList();

void main() {
  group('StoredTrace', () {
    test('of gives the JSON Data of the trace, after the redaction', () {
      final stored = StoredTrace.of(
        _trace('req_1', steps: [const NoteRecorded(.zero, 'reason', 'a long text')]),
        redaction: const Redaction.standard(maxValueLength: 6),
      ).valueOrNull!;
      expect((stored.requestId, stored.status, stored.startedAt), ('req_1', 200, DateTime.utc(2026, 12, 8, 12)));
      expect(stored.data['startedAt'], '2026-12-08T12:00:00.000Z');
      expect(((stored.data['steps']! as List).single as Map)['value'], 'a long… (11 characters)');
    });

    test('of keeps a trace with a note that is not a finite number, and writes the number as text', () {
      final stored = StoredTrace.of(
        _trace(
          'req_1',
          steps: const [NoteRecorded(.zero, 'ratio', double.nan), NoteRecorded(.zero, 'max', double.infinity)],
        ),
      ).valueOrNull;
      expect((stored!.data['steps']! as List).map((step) => (step as Map)['value']), ['NaN', 'Infinity']);
    });

    test('fromData reads the Data again', () {
      final stored = _stored('req_1', status: 404);
      final read = StoredTrace.fromData(stored.data).valueOrNull!;
      expect((read.requestId, read.status), ('req_1', 404));
      expect(read.data, stored.data);
    });

    test('fromData reports each problem of bad Data', () {
      final issues = StoredTrace.fromData({'requestId': 3, 'status': 'ok'}).issuesOrNull!;
      expect(issues.map((issue) => issue.at.pointer), unorderedEquals(['/requestId', '/status', '/startedAt']));
    });

    test('fromData fails for Data that is not an object', () {
      expect(StoredTrace.fromData('text').issuesOrNull, isNotNull);
    });
  });

  group('RingBufferTraceStore', () {
    group('with three traces', () {
      late RingBufferTraceStore store;
      setUp(() async {
        store = RingBufferTraceStore();
        await store.save(_stored('req_1'));
        await store.save(_stored('req_2'));
        await store.save(_stored('req_3'));
      });

      test('finds a trace by its request id', () async {
        expect((await store.find('req_2')).valueOrNull?.requestId, 'req_2');
        expect((await store.find('req_9')).valueOrNull, isNull);
      });

      test('gives the recent traces first', () async {
        expect(await _recentIds(store), ['req_3', 'req_2', 'req_1']);
        expect((await store.recent(limit: 1)).valueOrNull!.single.requestId, 'req_3');
      });
    });

    group('with a capacity of 2', () {
      late RingBufferTraceStore store;
      setUp(() async {
        store = RingBufferTraceStore(capacity: 2);
        await store.save(_stored('req_1'));
        await store.save(_stored('req_2'));
        await store.save(_stored('req_1', status: 500));
      });

      test('replaces the old trace with a new trace with the same id', () async {
        expect(await _recentIds(store), ['req_1', 'req_2']);
        expect((await store.find('req_1')).valueOrNull?.status, 500);
      });

      test('removes the oldest trace when it is full', () async {
        await store.save(_stored('req_3'));
        expect(store.length, 2);
        expect((await store.find('req_2')).valueOrNull, isNull);
      });
    });
  });
}
