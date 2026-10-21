import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/operations/traces.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  // #docregion test
  const debugKey = 'a-debug-key-of-32-characters-or-more';
  late RingBufferTraceStore store;
  late MkApp<NotesDeps> app;

  setUp(() {
    store = RingBufferTraceStore();
    app = MkApp(
      routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
      dependencies: (notes: NoteStore({'nte_1': const Note('Buy milk')})),
      work: const UnitOfWork.none(reason: 'the notes are in memory'),
      observability: Observability(traces: tracePolicyOf(store, debugKeys: [debugKey])),
    );
  });

  Future<List<String>> kept() async => [for (final trace in (await store.recent()).valueOrNull!) trace.requestId];

  test('a 200 with no debug header is not kept', () async {
    await app.send(MkRequest.get('/notes/nte_1'));
    expect(await kept(), isEmpty);
  });

  test('a signed debug header keeps the trace of that one request', () async {
    final header = DebugHeader.sign(debugKey);
    await app.send(MkRequest.get('/notes/nte_1').header(DebugHeader.name, header));
    expect(await kept(), ['req_1']);
    final trace = (await store.find('req_1')).valueOrNull!;
    expect(trace.status, 200);
  });

  test('a header with no correct signature is not trusted', () async {
    await app.send(MkRequest.get('/notes/nte_1').header(DebugHeader.name, 'forged'));
    expect(await kept(), isEmpty);
  });
  // #enddocregion test

  // #docregion explain
  test('a dry run stops before the handler, and changes nothing', () async {
    final handled = await app.app.explain(MkRequest.get('/notes/nte_9').toRaw().valueOrNull!);
    expect(handled.response.status, 204);
    expect(handled.trace.terminalNode, Node.handle);
  });
  // #enddocregion explain
}
