import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:test/test.dart';
import 'package:treble/treble.dart' as treble;

final class _Clock implements Clock {
  const _Clock(this.time);
  final DateTime time;

  @override
  DateTime now() => time;
}

Checked<String> _read(RequestReader r) => r.build(() => 'x');

const _endpoint = Endpoint<String>.get(
  '/rates',
  name: 'GetRates',
  incoming: RequestContract<String>(name: 'IncomingGetRates', read: _read),
  authentication: Authentication.none,
  responses: {204: ResponseSpec.empty()},
);

RequestContext _ctx(DateTime? deadline) => RequestContext(requestId: 'req_1', endpoint: _endpoint, deadline: deadline);

void main() {
  final now = DateTime.utc(2026, 12, 8, 12);
  final clock = _Clock(now);

  test('with no deadline, the limits are the policy', () {
    const policy = treble.Timeouts(request: Duration(seconds: 5));
    expect(_ctx(null).timeouts(policy: policy, clock: clock), same(policy));
  });

  test('each limit ends the margin before the deadline, or earlier if the policy says so', () {
    final ctx = _ctx(now.add(const Duration(seconds: 3)));
    final timeouts = ctx.timeouts(
      policy: const treble.Timeouts(connect: Duration(seconds: 1), request: Duration(seconds: 10)),
      clock: clock,
    );
    expect(
      (timeouts.connect, timeouts.socket, timeouts.request),
      (
        const Duration(seconds: 1),
        const Duration(milliseconds: 2750),
        const Duration(milliseconds: 2750),
      ),
    );
    expect(ctx.timeouts(margin: Duration.zero, clock: clock).request, const Duration(seconds: 3));
  });

  test('after the deadline, each limit is 1 millisecond, so the call stops at once', () {
    final timeouts = _ctx(now.add(const Duration(milliseconds: 100))).timeouts(clock: clock);
    expect(
      (timeouts.connect, timeouts.socket, timeouts.request),
      (
        const Duration(milliseconds: 1),
        const Duration(milliseconds: 1),
        const Duration(milliseconds: 1),
      ),
    );
  });
}
