import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

const item = Contract<int>(name: 'OutgoingNumber', schema: ObjectRule(_read), toData: _toData);

Checked<int> _read(ObjectReader r) {
  final n = r.required('n', const Integer(min: 0));
  return r.build(() => n());
}

Object? _toData(int n) => {'n': n};

const numbers = Endpoint<String>.get(
  '/numbers/:kind',
  name: 'StreamNumbers',
  incoming: RequestContract<String>(name: 'IncomingNumbers', read: _kind),
  authentication: Authentication.none,
  responses: {200: ResponseSpec.stream(item)},
);

Checked<String> _kind(RequestReader r) {
  final kind = r.path('kind', const TextRule());
  return r.build(() => kind());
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
        if (incoming == 'fail') Fail<int>(Issues.single(const NotFound('number', '3'))),
      ]),
    ),
  );
}

void main() {
  final app = MkApp<String>(routes: [Route.of(numbers, (_) => const _Numbers())], dependencies: 'deps');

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

  test('a body that is not a stream is a Fail for items', () async {
    final missing = await app.send(MkRequest.get('/none'));
    expect(missing.items(item), isFail());
  });
}
