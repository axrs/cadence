import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final _now = DateTime.utc(2026, 12, 13, 10);
final _down = Fail<int>(Issues.single(const UpstreamFailed('rates', upstreamStatus: 500)));

/// A call that counts its runs and gives [result].
final class _Call {
  _Call(this.result);
  Checked<int> result;
  var runs = 0;

  Future<Checked<int>> call() async {
    runs++;
    return result;
  }
}

/// Answers with the result of a call to the rates service, through the breaker and the status check.
final class _Rates extends ActionHandler<String> {
  _Rates(this.breaker, this.statuses);
  final CircuitBreaker breaker;
  final List<int> statuses;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final result = await ctx.outbound(
      'rates',
      method: HttpMethod.get,
      route: '/rates/{currency}',
      status: (status) => status,
      accept: {404},
      retryAfter: (_) => '7',
      breaker: breaker,
      (headers) async => statuses.removeAt(0),
    );
    return switch (result) {
      Pass(value: 404) => Reply.fail(NotFound('rate', id: incoming)),
      Pass() => const Reply.noContent(),
      Fail(:final issues) => Reply.reject(issues),
    };
  }
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

const _endpoint = Endpoint<String>(
  name: 'Convert',
  method: HttpMethod.get,
  path: '/convert/:id',
  incoming: RequestContract<String>(name: 'IncomingConvert', read: _readId),
  authentication: .none,
  responses: {},
  issues: {NotFound.info, UpstreamFailed.info, UpstreamUnavailable.info},
);

void main() {
  late MkClock clock;
  late CircuitBreaker breaker;

  setUp(() {
    clock = MkClock(_now);
    breaker = CircuitBreaker(
      'rates',
      failureRate: 0.5,
      window: const Duration(seconds: 10),
      minimumCalls: 4,
      openFor: const Duration(seconds: 30),
      halfOpenCalls: 2,
      clock: clock,
    );
  });

  group('closed', () {
    test('stays closed below the minimum of calls, and below the failure rate', () async {
      for (var i = 0; i < 3; i++) {
        await breaker.run(_Call(_down).call);
      }
      expect(breaker.state, BreakerState.closed);
      final mixed = CircuitBreaker('rates', minimumCalls: 4, failureRate: 0.6, clock: clock);
      for (final result in [_down, const Pass(1), _down, const Pass(1)]) {
        await mixed.run(_Call(result).call);
      }
      expect(mixed.state, BreakerState.closed);
    });

    test('counts only the results in the window', () async {
      for (var i = 0; i < 3; i++) {
        await breaker.run(_Call(_down).call);
      }
      clock.advance(const Duration(seconds: 11));
      await breaker.run(_Call(_down).call);
      expect(breaker.state, BreakerState.closed);
    });

    test('a Fail that is not a fault of the service passes', () async {
      for (var i = 0; i < 4; i++) {
        await breaker.run(_Call(Fail(Issues.single(const NotFound('rate', id: 'x')))).call);
      }
      expect(breaker.state, BreakerState.closed);
      expect(CircuitBreaker.isFailure(Fail(Issues.single(const UpstreamTimedOut('rates')))), isTrue);
      expect(CircuitBreaker.isFailure(const Pass(1)), isFalse);
    });
  });

  group('open', () {
    setUp(() async {
      for (var i = 0; i < 4; i++) {
        await breaker.run(_Call(i.isEven ? _down : const Pass(1)).call);
      }
    });

    test('opens at the failure rate, and refuses at once with the time left open', () async {
      expect(breaker.state, BreakerState.open);
      clock.advance(const Duration(seconds: 10));
      final call = _Call(const Pass(1));
      final result = await breaker.run(call.call);
      expect(call.runs, 0);
      final kind = result.issuesOrNull!.single.kind as UpstreamUnavailable;
      expect((kind.service, kind.retryAfter), ('rates', const Duration(seconds: 20)));
      expect(breaker.retryAfter, const Duration(seconds: 20));
    });

    test('is half open after openFor, and closes when each trial passes', () async {
      clock.advance(const Duration(seconds: 30));
      expect(breaker.state, BreakerState.halfOpen);
      expect(breaker.retryAfter, isNull);
      await breaker.run(_Call(const Pass(1)).call);
      expect(breaker.state, BreakerState.halfOpen);
      await breaker.run(_Call(const Pass(1)).call);
      expect(breaker.state, BreakerState.closed);
    });

    test('a failed trial opens the breaker again', () async {
      clock.advance(const Duration(seconds: 30));
      await breaker.run(_Call(_down).call);
      expect(breaker.state, BreakerState.open);
      expect(breaker.retryAfter, const Duration(seconds: 30));
    });

    test('a half-open breaker lets only halfOpenCalls trials run at the same time', () async {
      clock.advance(const Duration(seconds: 30));
      final gate = Completer<Checked<int>>();
      final first = breaker.run(() => gate.future);
      final second = breaker.run(() => gate.future);
      final third = _Call(const Pass(1));
      final refused = await breaker.run(third.call);
      expect(third.runs, 0);
      expect(refused.issuesOrNull!.single.kind, isA<UpstreamUnavailable>());
      gate.complete(const Pass(1));
      await Future.wait([first, second]);
      expect(breaker.state, BreakerState.closed);
    });

    test('a call that throws is a failure, and run does not throw', () async {
      clock.advance(const Duration(seconds: 30));
      final result = await breaker.run<int>(() => throw StateError('bug'));
      expect(result.issuesOrNull!.single.kind, isA<Unexpected>());
      expect(breaker.state, BreakerState.open);
    });
  });

  test('the gauge and the health check give the state', () async {
    final registry = MetricRegistry(clock: clock);
    breaker.registerIn(registry);
    final check = HealthCheck.breaker(breaker);
    expect(check.name, 'breaker.rates');
    expect(registry.gauge('cadence.breaker.state{name=rates}', () => -1).value, 0);
    for (var i = 0; i < 4; i++) {
      await breaker.run(_Call(_down).call);
    }
    expect(registry.gauge('cadence.breaker.state{name=rates}', () => -1).value, 2);
    final health = (await check.run()).health;
    expect((health.isHealthy, health.message), (true, 'open for 30 more seconds'));
  });

  group('Bulkhead', () {
    test('refuses at once when full, and lets a call through when one ends', () async {
      final bulkhead = Bulkhead('rates', maxConcurrent: 1);
      final registry = MetricRegistry(clock: clock);
      bulkhead.registerIn(registry);
      final gate = Completer<Checked<int>>();
      final first = bulkhead.run(() => gate.future);
      expect(bulkhead.active, 1);
      expect(registry.gauge('cadence.bulkhead.active{name=rates}', () => -1).value, 1);
      final call = _Call(const Pass(2));
      final refused = await bulkhead.run(call.call);
      expect(call.runs, 0);
      expect(refused.issuesOrNull!.single.kind.params, {'service': 'rates'});
      gate.complete(const Pass(1));
      expect((await first).valueOrNull, 1);
      expect((await bulkhead.run(call.call)).valueOrNull, 2);
      expect(bulkhead.active, 0);
      expect((await bulkhead.run<int>(() => throw StateError('bug'))).issuesOrNull!.single.kind, isA<Unexpected>());
      expect(bulkhead.active, 0);
    });
  });

  group('ctx.outbound', () {
    test('a status check fails the call, the breaker counts it, and an open breaker gives 503 with no call', () async {
      final statuses = [500, 404, 503, 502];
      final app = MkApp<String>(
        routes: [Route.of(_endpoint, (_) => _Rates(breaker, statuses))],
        deps: 'deps',
        work: const UnitOfWork.none(reason: 'a test of the breaker'),
      );
      expect((await app.send(MkRequest.get('/convert/a'))).status, 502);
      expect((await app.send(MkRequest.get('/convert/b'))).status, 404);
      final unavailable = await app.send(MkRequest.get('/convert/c'));
      expect((unavailable.status, unavailable.headers['retry-after']), (503, '7'));
      expect((await app.send(MkRequest.get('/convert/d'))).status, 502);
      expect(breaker.state, BreakerState.open);

      clock.advance(const Duration(seconds: 12));
      final refused = await app.send(MkRequest.get('/convert/e'));
      expect(refused.status, 503);
      expect(refused.headers['retry-after'], '18');
      expect(refused, hasIssue(code: 'cadence.upstream_unavailable'));
      expect(statuses, isEmpty, reason: 'the open breaker made no call');
      final step = app.sent.last.trace.steps.whereType<OutboundCall>().single;
      expect(step.status, isNull);
      expect(step.issues?.single.kind.params, {'service': 'rates', 'retryAfter': 18});
    });
  });
}
