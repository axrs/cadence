import 'dart:async';
import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> readMode(RequestReader r) {
  final mode = r.path('mode', const TextRule());
  return r.build(() => mode.value);
}

/// The requests that wait in the handler. Complete one to let its request end.
final held = <Completer<void>>[];

/// The controllers of the streams that the handler gave.
final streams = <StreamController<List<int>>>[];

/// A handler that does what the path tells:
///
/// - `hold`: waits until the test completes its completer in [held].
/// - `throws`: throws.
/// - `stream`: gives a stream that the test controls with [streams].
/// - another value: answers at once.
final class SlowHandler extends ActionHandler<String> {
  const SlowHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    switch (incoming) {
      case 'hold':
        final gate = Completer<void>();
        held.add(gate);
        await gate.future;
      case 'throws':
        throw StateError('the handler failed');
      case 'stream':
        final controller = StreamController<List<int>>();
        streams.add(controller);
        return Reply.ok(RawPayload(EncodedBody.stream(controller.stream, contentType: 'text/plain')));
    }
    return const Reply.noContent();
  }
}

/// Keeps each value of the gauge of the requests in flight of the process.
final class Gauges extends MetricExport {
  final values = <int>[];

  @override
  void record(Metric metric) {
    if (metric.name == StandardMetrics.serverInFlight) values.add(metric.value.toInt());
  }
}

final run = Route<String, String>.of(
  const Endpoint<String>.get(
    '/run/:mode',
    name: 'Run',
    incoming: RequestContract<String>(name: 'IncomingRun', read: readMode),
    authentication: .none,
    responses: {200: ResponseSpec.empty(), 204: ResponseSpec.empty()},
  ),
  (_) => const SlowHandler(),
);

/// Makes an app with the limit [inFlight], the route `/run/:mode` and the open admin route `ping`.
MkApp<String> app({int? inFlight = 2, Gauges? gauges, bool strict = true}) => MkApp<String>(
  routes: [
    run,
    ...adminRoutes<String>(open: {AdminRoute.ping}),
  ],
  dependencies: 'deps',
  strict: strict,
  security: SecurityPolicy.strict(limits: RequestLimits.standard(inFlight: inFlight)),
  observability: Observability(
    metrics: gauges ?? Gauges(),
    logs: LogPolicy.json(write: (_) {}),
  ),
);

/// Sends a GET to [path] through `App.handle`, so that the test reads the stream of the body.
Future<Handled> handle(MkApp<String> app, String path) async {
  final raw = MkRequest.get(path).toRaw(codecs: app.app.codecs, versions: app.app.versions).valueOrNull!;
  return app.app.handle(raw);
}

void main() {
  setUp(() {
    held.clear();
    streams.clear();
  });

  void releaseAll() {
    for (final gate in [...held]) {
      if (!gate.isCompleted) gate.complete();
    }
  }

  test('a full process gives 503 with Retry-After at is_overloaded, and the admin routes still answer', () async {
    final gauges = Gauges();
    final shop = app(gauges: gauges);
    final all = shop.sendConcurrently([for (var i = 0; i < 3; i++) MkRequest.get('/run/hold')]);
    await pumpEventQueue();
    expect(held, hasLength(2));

    final ping = await shop.send(MkRequest.get('/_admin/ping'));
    expect(ping, hasStatus(200));
    expect(
      ping.trace.steps.whereType<NodeVisited>().map((step) => (step.node, step.answer)),
      contains((Node.isOverloaded, Answer.skipped)),
    );

    releaseAll();
    final responses = await all;
    expect([for (final response in responses) response.status], [204, 204, 503]);
    final shed = responses[2];
    expect(shed, hasHeader('retry-after', ['1']));
    expect(shed, hasIssue(code: 'cadence.unavailable'));
    expect(shed.trace.terminalNode, Node.isOverloaded);
    expect(held, hasLength(2), reason: 'the refused request did not reach the handler');
    expect(gauges.values.reduce((a, b) => a > b ? a : b), 2);
    expect(gauges.values.last, 0);
    expect(await shop.send(MkRequest.get('/run/fast')), hasStatus(204));
  });

  test('Retry-After comes from RequestLimits.inFlightRetryAfter', () async {
    final shop = MkApp<String>(
      routes: [run],
      dependencies: 'deps',
      security: const SecurityPolicy.strict(
        limits: RequestLimits.standard(inFlight: 1, inFlightRetryAfter: Duration(seconds: 7)),
      ),
    );
    final first = shop.send(MkRequest.get('/run/hold'));
    await pumpEventQueue();
    expect(await shop.send(MkRequest.get('/run/fast')), hasHeader('retry-after', ['7']));
    releaseAll();
    expect(await first, hasStatus(204));
  });

  test('a handler that throws frees its slot', () async {
    final shop = app(inFlight: 1, strict: false);
    expect(await shop.send(MkRequest.get('/run/throws')), hasStatus(500));
    expect(await shop.send(MkRequest.get('/run/fast')), hasStatus(204));
  });

  test('a stream keeps its slot until the stream ends, and a cancel frees it', () async {
    final gauges = Gauges();
    final shop = app(inFlight: 1, gauges: gauges);
    final streamed = await handle(shop, '/run/stream');
    expect((await handle(shop, '/run/fast')).response.status, 503);

    final read = streamed.response.body.stream!.toList();
    streams.single.add(utf8.encode('data'));
    unawaited(streams.single.close());
    expect(await read, [utf8.encode('data')]);
    expect(gauges.values.last, 0);

    final again = await handle(shop, '/run/stream');
    final subscription = again.response.body.stream!.listen((_) {});
    await pumpEventQueue();
    await subscription.cancel();
    expect((await handle(shop, '/run/fast')).response.status, 204);
  });

  test('with no limit, the trace has no is_overloaded and no gauge', () async {
    final gauges = Gauges();
    final shop = app(inFlight: null, gauges: gauges);
    final res = await shop.send(MkRequest.get('/run/fast'));
    expect(res, hasStatus(204));
    expect(res.trace.steps.whereType<NodeVisited>().map((step) => step.node), isNot(contains(Node.isOverloaded)));
    expect(gauges.values, isEmpty);
  });

  test('App.build gives each wrong value of the limit', () {
    final built = App.build<String, String>(
      routes: [run],
      root: 'deps',
      work: const UnitOfWork.none(reason: 'a test'),
      security: const SecurityPolicy.strict(
        limits: RequestLimits.standard(inFlight: 0, inFlightRetryAfter: Duration.zero),
      ),
    );
    expect(
      [for (final issue in built.issuesOrNull!) (issue.hint! as Because).reason],
      [
        'security.limits: RequestLimits.inFlight is 0, but it must be 1 or more. Give null for no limit.',
        'security.limits: RequestLimits.inFlightRetryAfter is 0:00:00.000000, but it must be longer than 0.',
      ],
    );
  });
}
