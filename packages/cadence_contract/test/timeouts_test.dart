import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  test('over gives the value of the base for each null field', () {
    const own = Timeouts(bodyIdle: Duration(minutes: 1));
    expect(
      own.over(.standard),
      const Timeouts(request: Duration(seconds: 30), bodyIdle: Duration(minutes: 1), write: Duration(seconds: 30)),
    );
    expect(Timeouts.none.over(.standard), Timeouts.standard);
  });

  test('none has no value, and the Data has only the fields with a value', () {
    expect(Timeouts.none.isNone, isTrue);
    expect(Timeouts.standard.isNone, isFalse);
    expect(Timeouts.none.toData(), isEmpty);
    expect(const Timeouts(write: Duration(seconds: 2)).toData(), {'writeMs': 2000});
  });

  test('an endpoint has no time limits of its own by default', () {
    const endpoint = Endpoint.get(
      '/a',
      name: 'GetA',
      incoming: RequestContract(name: 'IncomingA', read: _nothing),
      authentication: .none,
      responses: {204: ResponseSpec.empty()},
    );
    expect(endpoint.timeouts, Timeouts.none);
  });
}

Checked<Object?> _nothing(RequestReader r) => r.build(() => null);
