import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/slow_handler.dart';

/// Keeps each value of the gauge of the requests in flight of the process.
final class Gauges implements MetricExport {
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
    ...adminRoutes<String>(open: {.ping}),
  ],
  deps: 'deps',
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
    for (final gate in held.toList()) {
      if (!gate.isCompleted) gate.complete();
    }
  }

  test('two views of one app with App.only share the limit of the process', () async {
    // dart_frog makes one `App.only` for each file route. `inFlight` is a limit of the process (D129).
    final whole = app(inFlight: 1).app;
    final views = [
      whole.only([run]).valueOrNull!,
      whole.only([run]).valueOrNull!,
    ];
    Future<Handled> send(App<String, String> view, String path) =>
        view.handle(MkRequest.get(path).toRaw(codecs: view.codecs, versions: view.versions).valueOrNull!);

    final first = send(views.first, '/run/hold');
    await pumpEventQueue();
    final second = await send(views.last, '/run/fast');
    releaseAll();
    expect(((await first).response.status, second.response.status), (204, 503));
  });

  group('a full process', () {
    late Gauges gauges;
    late MkApp<String> shop;
    late MkResponse ping;
    late List<MkResponse> responses;
    setUp(() async {
      gauges = Gauges();
      shop = app(gauges: gauges);
      final all = shop.sendConcurrently(List.generate(3, (_) => MkRequest.get('/run/hold')));
      await pumpEventQueue();
      ping = await shop.send(MkRequest.get('/_admin/ping'));
      releaseAll();
      responses = await all;
    });

    test('lets the limit of requests reach the handler, and refuses the next one', () {
      expect(responses.map((response) => response.status), [204, 204, 503]);
      expect(held, hasLength(2));
    });

    test('gives 503 with Retry-After at is_overloaded', () {
      final shed = responses[2];
      expect(shed, allOf(hasHeader('retry-after', ['1']), hasIssue(code: 'cadence.unavailable')));
      expect(shed.trace.terminalNode, Node.isOverloaded);
    });

    test('still answers the admin routes, with is_overloaded skipped', () {
      expect(ping, hasStatus(200));
      expect(
        ping.trace.steps.whereType<NodeVisited>().map((step) => (step.node, step.answer)),
        contains((Node.isOverloaded, Answer.skipped)),
      );
    });

    test('gives the gauge of the requests in flight, to the limit and then back to 0', () {
      expect((gauges.values.reduce(max), gauges.values.last), (2, 0));
    });

    test('answers again after the requests end', () async {
      expect(await shop.send(MkRequest.get('/run/fast')), hasStatus(204));
    });
  });

  test('Retry-After comes from RequestLimits.inFlightRetryAfter', () async {
    final shop = MkApp<String>(
      routes: [run],
      deps: 'deps',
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

  test('a stream keeps its slot until the stream ends', () async {
    final gauges = Gauges();
    final shop = app(inFlight: 1, gauges: gauges);
    final streamed = await handle(shop, '/run/stream');
    expect((await handle(shop, '/run/fast')).response.status, 503);
    final read = streamed.response.body.stream!.toList();
    streams.single.add(utf8.encode('data'));
    unawaited(streams.single.close());
    expect(await read, [utf8.encode('data')]);
    expect(gauges.values.last, 0);
  });

  test('a cancel of a stream frees its slot', () async {
    final shop = app(inFlight: 1);
    final subscription = (await handle(shop, '/run/stream')).response.body.stream!.listen((_) {});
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
        limits: RequestLimits.standard(inFlight: 0, inFlightRetryAfter: .zero),
      ),
    );
    expect(
      built.issuesOrNull!.map((issue) => (issue.hint! as Because).reason),
      [
        'security.limits: RequestLimits.inFlight is 0, but it must be 1 or more. Give null for no limit.',
        'security.limits: RequestLimits.inFlightRetryAfter is 0:00:00.000000, but it must be longer than 0.',
      ],
    );
  });
}
