import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:test/test.dart';

StoredTrace _stored(String requestId, {int status = 200}) => StoredTrace.of(
  DecisionTrace(
    requestId: RequestId(requestId),
    startedAt: DateTime.utc(2026, 12, 8, 12),
    duration: const Duration(milliseconds: 3),
    status: status,
    terminalNode: .isServiceAvailable,
    steps: const [],
  ),
).valueOrNull!;

List<String> _ids(List<StoredTrace> traces) => [for (final trace in traces) trace.requestId];

void main() {
  late Directory temp;

  setUp(() async => temp = await Directory.systemTemp.createTemp('traces'));
  tearDown(() => temp.delete(recursive: true));

  test('a store with no directory has no recent traces', () async {
    expect((await FileTraceStore('${temp.path}/traces').recent()).valueOrNull, isEmpty);
  });

  group('with three traces', () {
    late FileTraceStore store;
    late List<bool> saved;
    setUp(() async {
      store = FileTraceStore('${temp.path}/traces');
      saved = [];
      await Future.forEach([
        'req_1',
        'req/2',
        'req_3',
      ], (id) async => saved.add((await store.save(_stored(id))).isPass));
    });

    test('keeps each trace in a file', () {
      expect(saved, [true, true, true]);
    });

    test('finds a trace by id', () async {
      expect((await store.find('req/2')).valueOrNull?.requestId, 'req/2');
      expect((await store.find('req_9')).valueOrNull, isNull);
    });

    test('gives the recent traces first, to the limit', () async {
      expect(_ids((await store.recent()).valueOrNull!), ['req_3', 'req/2', 'req_1']);
      expect(_ids((await store.recent(limit: 2)).valueOrNull!), ['req_3', 'req/2']);
    });
  });

  test('a new store on the same directory reads the traces, and continues the sequence', () async {
    await FileTraceStore(temp.path).save(_stored('req_1'));
    final again = FileTraceStore(temp.path);
    await again.save(_stored('req_2'));
    expect(_ids((await again.recent()).valueOrNull!), ['req_2', 'req_1']);
  });

  test('a trace with the same id replaces the old one, and the oldest files go when the store is full', () async {
    final store = FileTraceStore(temp.path, maxTraces: 2);
    await store.save(_stored('req_1'));
    await store.save(_stored('req_2'));
    await store.save(_stored('req_1', status: 500));
    expect(_ids((await store.recent()).valueOrNull!), ['req_1', 'req_2']);
    expect((await store.find('req_1')).valueOrNull?.status, 500);
    await store.save(_stored('req_3'));
    expect(_ids((await store.recent()).valueOrNull!), ['req_3', 'req_1']);
    expect(temp.listSync(), hasLength(2));
  });

  test('a file that is not a trace is not in the result', () async {
    final store = FileTraceStore(temp.path);
    await store.save(_stored('req_1'));
    File('${temp.path}/999999999999-bad.json').writeAsStringSync('{not json');
    File('${temp.path}/999999999998-other.json').writeAsStringSync('{"requestId": 1}');
    expect(_ids((await store.recent()).valueOrNull!), ['req_1']);
  });

  test('an error of the file system gives a Fail with Unexpected', () async {
    final file = File('${temp.path}/file')..writeAsStringSync('x');
    final result = await FileTraceStore('${file.path}/traces').save(_stored('req_1'));
    expect(result.issuesOrNull!.single.kind, isA<Unexpected>());
  });
}
