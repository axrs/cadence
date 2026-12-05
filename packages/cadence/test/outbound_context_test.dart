import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/memory_job_store.dart';

const _caller = SpanContext('4bf92f3577b34da6a3ce929d0e0e4736', '00f067aa0ba902b7');
final _start = DateTime.utc(2026, 12, 13, 10);
final _traceparent = RegExp(r'^00-([0-9a-f]{32})-([0-9a-f]{16})-01$');

/// An effect that the handler records.
final class Called {
  const Called();
}

/// Keeps the context of the request and records one effect.
final class _Keep extends ActionHandler<String> {
  _Keep(this.contexts);
  final List<RequestContext> contexts;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    contexts.add(ctx);
    ctx.effects.record(const Called());
    return const Reply.noContent();
  }
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

const _endpoint = Endpoint<String>(
  name: 'Call',
  method: HttpMethod.get,
  path: '/calls/:id',
  incoming: RequestContract<String>(name: 'IncomingCall', read: _readId),
  authentication: .none,
  responses: {},
);

RawRequest _get({Map<String, String> headers = const {}, DateTime? deadline}) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse('/calls/c1'),
  headers: Headers.of(headers),
  body: RequestBody.empty(),
  meta: RequestMeta(requestId: const RequestId('req_1'), source: 'test', deadline: deadline),
);

Object? _same(String value) => value;

const _command = Contract<String>(name: 'IncomingCommand', schema: TextRule(minLength: 1), toData: _same);

/// Keeps the context of each attempt.
final class _Run extends JobHandler<String> {
  const _Run(this.contexts);
  final List<JobContext> contexts;

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    contexts.add(ctx);
    return const Pass(JobOutcome.done());
  }
}

/// An export that keeps each span.
final class _Spans implements SpanExport {
  final spans = <Span>[];

  @override
  void record(Span span) => spans.add(span);
}

void main() {
  group('SpanContext', () {
    test('a child has the same trace and tracestate, and a new span id', () {
      const span = SpanContext('4bf92f3577b34da6a3ce929d0e0e4736', '00f067aa0ba902b7', tracestate: 'v=1');
      final child = span.child();
      expect((child.traceId, child.tracestate), (span.traceId, 'v=1'));
      expect(child.spanId, isNot(span.spanId));
      expect(child.headers, {'traceparent': child.traceparent, 'tracestate': 'v=1'});
      expect(_caller.headers, {'traceparent': _caller.traceparent});
    });

    test('parse keeps a correct tracestate, and drops one that is not correct', () {
      expect(SpanContext.parse(_caller.traceparent, tracestate: ' a=1,b=2 ')?.tracestate, 'a=1,b=2');
      expect(SpanContext.parse(_caller.traceparent, tracestate: '')?.tracestate, isNull);
      expect(SpanContext.parse(_caller.traceparent, tracestate: 'a=1\nb=2')?.tracestate, isNull);
      expect(SpanContext.parse(_caller.traceparent, tracestate: 'a=${'x' * 512}')?.tracestate, isNull);
      expect(SpanContext.parse('bad', tracestate: 'a=1'), isNull);
    });

    test('the tracestate is part of the equality', () {
      expect(_caller, isNot(SpanContext(_caller.traceId, _caller.spanId, tracestate: 'a=1')));
      expect(
        SpanContext(_caller.traceId, _caller.spanId, tracestate: 'a=1'),
        SpanContext(_caller.traceId, _caller.spanId, tracestate: 'a=1'),
      );
    });
  });

  group('the request context', () {
    late List<RequestContext> contexts;
    late List<String> delivered;
    late App<String, String> app;

    setUp(() {
      contexts = [];
      delivered = [];
      app = App.build<String, String>(
        routes: [Route.of(_endpoint, (_) => _Keep(contexts))],
        root: 'deps',
        work: const UnitOfWork.none(reason: 'a test of the trace context'),
        effects: EffectHandling(
          registry: EffectRegistry<String>([
            EffectRoute.afterCommit<Called, String>(
              handle: (_, ctx, _) async {
                delivered.add('${ctx.trace?.traceparent} ${ctx.trace?.tracestate}');
                return Checked.ok;
              },
            ),
          ]),
        ),
        observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
      ).valueOrNull!;
    });

    test('ctx.trace is the server span, in the trace of the caller, with the tracestate of the caller', () async {
      final handled = await app.handle(
        _get(headers: {'traceparent': _caller.traceparent, 'tracestate': 'vendor=abc'}),
      );
      await handled.afterResponse?.call();
      final ctx = contexts.single;
      expect(ctx.trace, handled.trace.span);
      expect(ctx.trace.traceId, _caller.traceId);
      expect(ctx.trace.spanId, isNot(_caller.spanId));
      expect(ctx.trace.tracestate, 'vendor=abc');
      expect(handled.trace.parentSpanId, _caller.spanId);
      // An effect after the response gets the same span and tracestate.
      expect(delivered, ['${ctx.trace.traceparent} vendor=abc']);
    });

    test('outboundHeaders gives a new child span for each call, and the request id if the app asks', () async {
      await app.handle(_get(headers: {'traceparent': _caller.traceparent, 'tracestate': 'vendor=abc'}));
      final ctx = contexts.single;
      final first = ctx.outboundHeaders();
      final second = ctx.outboundHeaders(requestId: true);
      expect(first.keys, ['traceparent', 'tracestate']);
      expect(second, {
        'traceparent': second['traceparent'],
        'tracestate': 'vendor=abc',
        'x-request-id': 'req_1',
      });
      final one = _traceparent.firstMatch(first['traceparent']!)!;
      final two = _traceparent.firstMatch(second['traceparent']!)!;
      expect((one[1], two[1]), (_caller.traceId, _caller.traceId));
      expect({one[2], two[2], ctx.trace.spanId}, hasLength(3));
    });

    test('a request with no traceparent drops its tracestate, and gets a new trace', () async {
      await app.handle(_get(headers: {'tracestate': 'vendor=abc'}));
      final ctx = contexts.single;
      expect(ctx.trace.tracestate, isNull);
      expect(ctx.outboundHeaders().keys, ['traceparent']);
    });

    test('timeLeft gives the time to the deadline less the margin, never less than zero', () async {
      await app.handle(_get());
      // The engine gives each request a deadline: the timeout of the endpoint, at most.
      final deadline = contexts.single.deadline!;
      final clock = MkClock(deadline.subtract(const Duration(seconds: 3)));
      final ctx = contexts.single;
      expect(ctx.timeLeft(clock: clock), const Duration(milliseconds: 2750));
      expect(ctx.timeLeft(margin: .zero, clock: clock), const Duration(seconds: 3));
      clock.advance(const Duration(seconds: 4));
      expect(ctx.timeLeft(clock: clock), Duration.zero);
      final none = RequestContext(requestId: const RequestId('req_2'), endpoint: _endpoint);
      expect(none.timeLeft(clock: clock), isNull);
    });

    test('a context with no trace recorder has a span in a new trace', () {
      final ctx = RequestContext(requestId: const RequestId('req_2'), endpoint: _endpoint);
      expect(ctx.trace.traceId, hasLength(32));
      expect(ctx.outboundHeaders(requestId: true)['x-request-id'], 'req_2');
    });
  });

  group('the effect context', () {
    test('trace comes from the traceparent and tracestate, and timeLeft from the deadline', () {
      final clock = MkClock(_start);
      final ctx = EffectContext(
        effectId: const EffectId('eff_1'),
        type: 'Called',
        requestId: const RequestId('req_1'),
        recordedAt: _start,
        traceparent: _caller.traceparent,
        tracestate: 'vendor=abc',
        deadline: _start.add(const Duration(seconds: 1)),
      );
      expect(ctx.trace, SpanContext(_caller.traceId, _caller.spanId, tracestate: 'vendor=abc'));
      final headers = ctx.outboundHeaders(requestId: true);
      expect(_traceparent.firstMatch(headers['traceparent']!)![1], _caller.traceId);
      expect((headers['tracestate'], headers['x-request-id']), ('vendor=abc', 'req_1'));
      expect(ctx.timeLeft(clock: clock), const Duration(milliseconds: 750));
    });

    test('a context with no traceparent has no trace, and no trace headers', () {
      final ctx = EffectContext(
        effectId: const EffectId('eff_1'),
        type: 'Called',
        requestId: const RequestId('req_1'),
        recordedAt: _start,
      );
      expect(ctx.trace, isNull);
      expect(ctx.outboundHeaders(), isEmpty);
      expect(ctx.timeLeft(), isNull);
    });
  });

  group('the job context', () {
    test('the runner gives each attempt the span that it exports', () async {
      final contexts = <JobContext>[];
      final spans = _Spans();
      final clock = MkClock(_start);
      final app = App.build<String, String>(
        routes: const [],
        root: 'deps',
        work: FakeUnitOfWork<String>(),
        effects: EffectHandling(registry: EffectRegistry<String>(const []), outbox: (_) => FakeOutboxStore()),
        jobs: Jobs(
          registry: JobRegistry([
            Job<String, String>(name: 'Run', incoming: _command, create: (_) => _Run(contexts)),
          ]),
          store: (_) => MemoryJobStore(),
        ),
        observability: Observability(
          logs: LogPolicy.json(write: (_) {}),
          spans: spans,
        ),
      );
      if (app case Fail(:final issues)) fail('$issues');
      await JobRunner.of(app.valueOrNull!, clock: clock).attempt(
        QueuedJob(jobId: const JobId('job_1'), name: 'Run', input: 'a', enqueuedAt: _start, dueAt: _start),
      );
      final ctx = contexts.single;
      final span = spans.spans.single;
      expect((ctx.trace.traceId, ctx.trace.spanId), (span.traceId, span.spanId));
      final headers = ctx.outboundHeaders(requestId: true);
      expect(_traceparent.firstMatch(headers['traceparent']!)![1], span.traceId);
      expect(headers['x-request-id'], 'job_1');
      expect(ctx.timeLeft(margin: .zero), ctx.deadline.difference(_start));
    });
  });
}
