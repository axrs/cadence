import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

const item = Contract<int>(name: 'OutgoingNumber', schema: ObjectRule(_read), toData: _toData);

Checked<int> _read(ObjectReader r) {
  final n = r.required('n', const Integer(min: 0));
  return r.build(() => n.value);
}

Object? _toData(int n) => {'n': n};

const numbers = Endpoint<String>.get(
  '/numbers/:kind',
  name: 'StreamNumbers',
  incoming: RequestContract<String>(name: 'IncomingNumbers', read: _kind),
  authentication: .none,
  responses: {200: ResponseSpec.stream(item)},
);

Checked<String> _kind(RequestReader r) {
  final kind = r.path('kind', const TextRule());
  return r.build(() => kind.value);
}

final class _Numbers extends ActionHandler<String> {
  const _Numbers();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.ok(
    StreamedPayload(
      item,
      Stream<Checked<int>>.fromIterable([
        const Pass(1),
        const Pass(2),
        if (incoming == 'fail') Fail<int>(Issues.single(const NotFound('number', id: '3'))),
      ]),
    ),
  );
}

void main() {
  final app = MkApp<String>(routes: [Route.of(numbers, (_) => const _Numbers())], deps: 'deps');

  test('items parses each item, and leaves out the problem item', () async {
    final ok = await app.send(MkRequest.get('/numbers/ok'));
    expect(ok.items(item), isPass([1, 2]));
    expect(ok.streamProblem, isPass(isNull));
    expect(ok, isNot(hasStreamProblem()));
    final failed = await app.send(MkRequest.get('/numbers/fail'));
    expect(failed.items(item), isPass([1, 2]));
    expect(failed.streamData.valueOrNull, hasLength(3));
  });

  test('hasStreamProblem matches the code and the status of the problem item, in NDJSON and in CSV', () async {
    final failed = await app.send(MkRequest.get('/numbers/fail'));
    expect(failed, hasStreamProblem(code: 'cadence.not_found', status: 404));
    expect(failed, isNot(hasStreamProblem(code: 'cadence.internal')));
    final csv = await app.send(MkRequest.get('/numbers/fail').header('accept', 'text/csv'));
    expect(csv, hasStreamProblem(code: 'cadence.not_found'));
    expect(csv.streamProblem.valueOrNull, containsPair('requestId', csv.headers.first('x-request-id')));
  });

  group('a stream of Server-Sent Events that ends with a problem', () {
    late MkResponse sse;
    setUp(() async => sse = await app.send(MkRequest.get('/numbers/fail').header('accept', 'text/event-stream')));

    test('events reads the name and the data of each event', () {
      final events = sse.events.valueOrNull!;
      expect(events.map((event) => event.event), ['message', 'message', 'error']);
      expect(events.take(2).map((event) => event.data), [
        {'n': 1},
        {'n': 2},
      ]);
      expect(events.lastOrNull?.data, containsPair('status', 404));
    });

    test('items reads the items of the events', () {
      expect(sse.items(item), isPass([1, 2]));
    });

    test('hasStreamProblem reads the problem of the last event', () {
      expect(sse, hasStreamProblem(code: 'cadence.not_found', status: 404));
    });
  });

  test('MkServerEvent.parse reads the fields, joins the data lines, and leaves out comments', () {
    const text = ': keep\n\nid: 7\nevent: price\nretry: 2000\ndata: [1,\ndata: 2]\n\n';
    final [MkServerEvent(:id, :event, :data, :retry)] = MkServerEvent.parse(text).valueOrNull!;
    expect((id, event, jsonEncode(data), retry), ('7', 'price', '[1,2]', const Duration(seconds: 2)));
    expect(MkServerEvent.parse('data: {\n\n'), isFail());
  });

  test('MkServerEvent.parse reads an empty name, a last block and retry as a browser does', () {
    const text = 'event:\nretry: +5\ndata: 1\n\ndata: 2';
    final [MkServerEvent(:event, :retry)] = MkServerEvent.parse(text).valueOrNull!;
    expect((event, retry), ('message', null));
  });

  test('a body that is not a stream is a Fail for items', () async {
    final missing = await app.send(MkRequest.get('/none'));
    expect(missing.items(item), isFail());
  });
}
