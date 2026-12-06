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

/// Reads the subject from `x-user`. With no `x-user`, the caller is anonymous.
final class HeaderAuth implements Authenticator<String> {
  const HeaderAuth();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, String deps) async => switch (request.header('x-user')) {
    null => const Anonymous(),
    final user => Authenticated(Identity(subject: user, issuer: 'test', kind: .user)),
  };
}

/// Keeps each value of the gauge of the requests in flight.
final class Gauges implements MetricExport {
  final values = <int>[];

  @override
  void record(Metric metric) {
    if (metric.name == StandardMetrics.inFlight) values.add(metric.value.toInt());
  }
}

MkApp<String> slowApp(
  List<RateLimit> limits, {
  Gauges? gauges,
  Authentication auth = .none,
  Duration? timeout,
}) => MkApp<String>(
  routes: [
    Route.of(
      Endpoint<String>.get(
        '/run/:mode',
        name: 'Run',
        incoming: const RequestContract<String>(name: 'IncomingRun', read: readMode),
        authentication: auth,
        responses: const {200: ResponseSpec.empty(), 204: ResponseSpec.empty()},
        rateLimits: limits,
        timeouts: Timeouts(request: timeout),
      ),
      (_) => const SlowHandler(),
    ),
  ],
  deps: 'deps',
  authenticator: const HeaderAuth(),
  observability: gauges == null
      ? null
      : Observability(
          metrics: gauges,
          logs: LogPolicy.json(write: (_) {}),
        ),
);

/// Sends a GET to [path] through `App.handle`, so that the test reads the stream of the body.
Future<Handled> handle(MkApp<String> app, String path) async {
  final raw = MkRequest.get(path).toRaw(codecs: app.app.codecs, versions: app.app.versions).valueOrNull!;
  return app.app.handle(raw);
}

/// A limit of 2 at the same time, with a queue of 1 that waits for 5 seconds.
const twoAndAQueue = RateLimit.concurrent(2, name: 'slow', queue: 1, wait: Duration(seconds: 5));

/// Sends four requests that wait, to an app with [twoAndAQueue], and gives back the slots in steps.
final class QueueRun {
  /// Sends the four requests to [app].
  QueueRun(MkApp<String> app) : _all = app.sendConcurrently([for (var i = 0; i < 4; i++) MkRequest.get('/run/hold')]);

  final Future<List<MkResponse>> _all;

  /// Gives the number of requests that hold a slot after the start.
  Future<int> heldAtStart() async {
    await pumpEventQueue();
    return held.length;
  }

  /// Ends the first request, and gives the number of requests that held a slot.
  Future<int> heldAfterOneEnds() async {
    held.first.complete();
    await pumpEventQueue();
    return held.length;
  }

  /// Ends each request, and gives the responses.
  ///
  /// The request in the queue gets a slot only after a slot is free. Thus free the slots two times.
  Future<List<MkResponse>> finish() async {
    await pumpEventQueue();
    _release();
    await pumpEventQueue();
    _release();
    return _all;
  }

  void _release() {
    for (final gate in held.where((gate) => !gate.isCompleted)) {
      gate.complete();
    }
  }
}

/// Builds an app whose concurrent limits have each kind of wrong value.
Checked<App<String, String>> wrongLimits() => App.build<String, String>(
  routes: [
    Route.of(
      const Endpoint<String>.get(
        '/run/:mode',
        name: 'Run',
        incoming: RequestContract<String>(name: 'IncomingRun', read: readMode),
        authentication: .none,
        responses: {204: ResponseSpec.empty()},
        rateLimits: [
          RateLimit.concurrent(0, name: 'none', queue: -1, wait: .zero),
          RateLimit.concurrent(1, name: 'by-context', by: .context),
        ],
      ),
      (_) => const SlowHandler(),
    ),
  ],
  root: 'deps',
  rateLimits: const RateLimits(
    defaults: [RateLimit.concurrent(1, name: '', wait: Duration(seconds: -1))],
  ),
);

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

  group('a limit of 2 with a queue of 1, and four requests', () {
    test('lets 2 requests pass, and the others wait', () async {
      final run = QueueRun(slowApp([twoAndAQueue]));
      expect(await run.heldAtStart(), 2);
      await run.finish();
    });

    test('gives a free slot to the request in the queue', () async {
      final run = QueueRun(slowApp([twoAndAQueue]));
      await run.heldAtStart();
      expect(await run.heldAfterOneEnds(), 3);
      await run.finish();
    });

    test('gives 503 with Retry-After to the request after the queue', () async {
      final responses = await QueueRun(slowApp([twoAndAQueue])).finish();

      expect(responses.map((response) => response.status), [204, 204, 204, 503]);
      expect(responses[3], hasHeader('retry-after', ['5']));
      expect(responses[3], hasIssue(code: 'cadence.unavailable'));
    });

    test('notes the queued request and the refused policy in the trace', () async {
      final responses = await QueueRun(slowApp([twoAndAQueue])).finish();
      expect(responses[2].trace.notesOf('rate_limit.queued'), ['slow']);
      expect(responses[3].trace.notesOf('rate_limit.policy'), ['slow']);
    });

    test('the gauge of the running requests goes to 2, then back to 0', () async {
      final gauges = Gauges();
      await QueueRun(slowApp([twoAndAQueue], gauges: gauges)).finish();
      expect((gauges.values.reduce((a, b) => a > b ? a : b), gauges.values.last), (2, 0));
    });
  });

  test('a wait that ends refuses the request', () async {
    final app = slowApp([
      const RateLimit.concurrent(1, name: 'slow', queue: 1, wait: Duration(milliseconds: 20)),
    ]);
    final first = app.send(MkRequest.get('/run/hold'));
    await pumpEventQueue();
    final second = await app.send(MkRequest.get('/run/fast'));
    expect(second, hasStatus(503));
    expect(second, hasHeader('retry-after', ['1']));
    releaseAll();
    expect(await first, hasStatus(204));
    expect(await app.send(MkRequest.get('/run/fast')), hasStatus(204));
  });

  group('a limit by subject', () {
    Future<List<MkResponse>> twoForSamOneForKim() async {
      final app = slowApp([const RateLimit.concurrent(1, name: 'per-user', by: .subject)], auth: .required);
      final all = app.sendConcurrently([
        MkRequest.get('/run/hold').header('x-user', 'sam'),
        MkRequest.get('/run/hold').header('x-user', 'sam'),
        MkRequest.get('/run/hold').header('x-user', 'kim'),
      ]);
      await pumpEventQueue();
      releaseAll();
      return all;
    }

    test('gives each subject its own count', () async {
      final responses = await twoForSamOneForKim();
      expect(responses.map((response) => response.status), [204, 429, 204]);
    });

    test('gives 429 with Retry-After and the name of the policy', () async {
      final refused = (await twoForSamOneForKim())[1];
      expect(refused, hasHeader('retry-after', ['1']));
      expect(refused, hasIssue(code: 'cadence.rate_limited', params: containsPair('policy', 'per-user')));
    });
  });

  test('a handler that throws gives back its slot', () async {
    final gauges = Gauges();
    final app = MkApp<String>(
      routes: slowApp([const RateLimit.concurrent(1, name: 'slow')]).app.routes,
      deps: 'deps',
      strict: false,
      observability: Observability(
        metrics: gauges,
        logs: LogPolicy.json(write: (_) {}),
      ),
    );
    expect(await app.send(MkRequest.get('/run/throws')), hasStatus(500));
    expect(await app.send(MkRequest.get('/run/fast')), hasStatus(204));
    expect(gauges.values.last, 0);
  });

  test('a request that times out gives back its slot', () async {
    final app = slowApp([
      const RateLimit.concurrent(1, name: 'slow'),
    ], timeout: const Duration(milliseconds: 20));
    expect(await app.send(MkRequest.get('/run/hold')), hasStatus(504));
    expect(held, hasLength(1), reason: 'the handler still runs');
    expect(await app.send(MkRequest.get('/run/fast')), hasStatus(204));
    releaseAll();
  });

  test('a stream keeps its slot until the stream ends', () async {
    final gauges = Gauges();
    final app = slowApp([const RateLimit.concurrent(1, name: 'slow')], gauges: gauges);
    final streamed = await handle(app, '/run/stream');
    expect(streamed.response.status, 200);
    expect((await handle(app, '/run/fast')).response.status, 503);

    final read = streamed.response.body.stream!.toList();
    streams.single.add(utf8.encode('data'));
    unawaited(streams.single.close());
    expect(await read, [utf8.encode('data')]);
    expect(gauges.values.last, 0);
    expect((await handle(app, '/run/fast')).response.status, 204);
  });

  test('a client that stops the stream gives back the slot', () async {
    final app = slowApp([const RateLimit.concurrent(1, name: 'slow')]);
    final streamed = await handle(app, '/run/stream');
    final subscription = streamed.response.body.stream!.listen((_) {});
    await pumpEventQueue();
    await subscription.cancel();
    expect((await handle(app, '/run/fast')).response.status, 204);
  });

  test('a HEAD request gives back the slot at once', () async {
    final app = slowApp([const RateLimit.concurrent(1, name: 'slow')]);
    final raw = MkRequest(
      HttpMethod.head,
      '/run/stream',
    ).toRaw(codecs: app.app.codecs, versions: app.app.versions).valueOrNull!;
    final headed = await app.app.handle(raw);
    expect(headed.response.status, 200);
    expect((await handle(app, '/run/fast')).response.status, 204);
  });

  for (final reason in [
    equals('rateLimits: the limit needs a name.'),
    startsWith('rateLimits: the wait of  is -0:00:01'),
    equals('Run: the limit of none is 0, but it must be 1 or more.'),
    equals('Run: the queue of none is -1, but it must be 0 or more.'),
    equals('Run: the wait of none is 0:00:00.000000, but it must be longer than 0.'),
    contains('by-context counts by context'),
  ]) {
    test('App.build gives the wrong value: ${reason.describe(StringDescription())}', () {
      final reasons = wrongLimits().issuesOrNull!.map((issue) => (issue.hint! as Because).reason);
      expect(reasons, contains(reason));
    });
  }
}
