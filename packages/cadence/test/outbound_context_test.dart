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

/// Builds an app with the job `Run`, which keeps each context in [contexts], and exports its spans to [spans].
App<String, String> _jobApp(List<JobContext> contexts, _Spans spans) => App.build<String, String>(
  routes: const [],
  root: 'deps',
  work: FakeUnitOfWork<String>(),
  effects: EffectHandling(registry: EffectRegistry<String>(const []), outbox: (_) => FakeOutboxStore()),
  jobs: Jobs(
    registry: JobRegistry([Job<String, String>(name: 'Run', incoming: _command, create: (_) => _Run(contexts))]),
    store: (_) => MemoryJobStore(),
  ),
  observability: Observability(
    logs: LogPolicy.json(write: (_) {}),
    spans: spans,
  ),
).valueOrNull!;

void main() {
  group('SpanContext', () {
    test('a child has the same trace and tracestate, and a new span id', () {
      const span = SpanContext('4bf92f3577b34da6a3ce929d0e0e4736', '00f067aa0ba902b7', tracestate: 'v=1');
      final child = span.child();
      expect((child.traceId, child.tracestate), (span.traceId, 'v=1'));
      expect(child.spanId, isNot(span.spanId));
    });

    test('the headers have the tracestate only if the span has one', () {
      final child = const SpanContext(
        '4bf92f3577b34da6a3ce929d0e0e4736',
        '00f067aa0ba902b7',
        tracestate: 'v=1',
      ).child();
      expect(child.headers, {'traceparent': child.traceparent, 'tracestate': 'v=1'});
      expect(_caller.headers, {'traceparent': _caller.traceparent});
    });

    test('parse keeps a correct tracestate, with no spaces at the ends', () {
      expect(SpanContext.tryParse(_caller.traceparent, tracestate: ' a=1,b=2 ')?.tracestate, 'a=1,b=2');
    });

    for (final (name, tracestate) in [
      ('an empty tracestate', ''),
      ('a tracestate with a line break', 'a=1\nb=2'),
      ('a tracestate that is too long', 'a=${'x' * 512}'),
    ]) {
      test('parse drops $name', () {
        expect(SpanContext.tryParse(_caller.traceparent, tracestate: tracestate)?.tracestate, isNull);
      });
    }

    test('parse gives null for a bad traceparent with a tracestate', () {
      expect(SpanContext.tryParse('bad', tracestate: 'a=1'), isNull);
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

    group('with the traceparent and the tracestate of a caller', () {
      late Handled handled;
      late RequestContext ctx;
      setUp(() async {
        handled = await app.handle(_get(headers: {'traceparent': _caller.traceparent, 'tracestate': 'vendor=abc'}));
        await handled.afterResponse?.call();
        ctx = contexts.single;
      });

      test('ctx.trace is the server span, a child of the span of the caller', () {
        expect(ctx.trace, handled.trace.span);
        expect((ctx.trace.traceId, handled.trace.parentSpanId), (_caller.traceId, _caller.spanId));
        expect(ctx.trace.spanId, isNot(_caller.spanId));
      });

      test('ctx.trace has the tracestate of the caller', () {
        expect(ctx.trace.tracestate, 'vendor=abc');
      });

      test('an effect after the response gets the same span and tracestate', () {
        expect(delivered, ['${ctx.trace.traceparent} vendor=abc']);
      });
    });

    group('outboundHeaders', () {
      late RequestContext ctx;
      setUp(() async {
        await app.handle(_get(headers: {'traceparent': _caller.traceparent, 'tracestate': 'vendor=abc'}));
        ctx = contexts.single;
      });

      test('gives the trace headers', () {
        expect(ctx.outboundHeaders().keys, ['traceparent', 'tracestate']);
      });

      test('gives the request id if the app asks', () {
        final headers = ctx.outboundHeaders(requestId: true);
        expect(headers, {'traceparent': headers['traceparent'], 'tracestate': 'vendor=abc', 'x-request-id': 'req_1'});
      });

      test('gives a new child span in the trace of the caller for each call', () {
        final one = _traceparent.firstMatch(ctx.outboundHeaders()['traceparent']!)!;
        final two = _traceparent.firstMatch(ctx.outboundHeaders()['traceparent']!)!;
        expect((one[1], two[1]), (_caller.traceId, _caller.traceId));
        expect({one[2], two[2], ctx.trace.spanId}, hasLength(3));
      });
    });

    test('a request with no traceparent drops its tracestate, and gets a new trace', () async {
      await app.handle(_get(headers: {'tracestate': 'vendor=abc'}));
      final ctx = contexts.single;
      expect(ctx.trace.tracestate, isNull);
      expect(ctx.outboundHeaders().keys, ['traceparent']);
    });

    group('timeLeft', () {
      late RequestContext ctx;
      late MkClock clock;
      setUp(() async {
        await app.handle(_get());
        ctx = contexts.single;
        // The engine gives each request a deadline: the timeout of the endpoint, at most.
        clock = MkClock(ctx.deadline!.subtract(const Duration(seconds: 3)));
      });

      test('gives the time to the deadline less the margin', () {
        expect(ctx.timeLeft(clock: clock), const Duration(milliseconds: 2750));
        expect(ctx.timeLeft(margin: .zero, clock: clock), const Duration(seconds: 3));
      });

      test('is never less than zero', () {
        clock.advance(const Duration(seconds: 4));
        expect(ctx.timeLeft(clock: clock), Duration.zero);
      });

      test('gives null for a context with no deadline', () {
        final none = RequestContext(requestId: const RequestId('req_2'), endpoint: _endpoint);
        expect(none.timeLeft(clock: clock), isNull);
      });
    });

    test('a context with no trace recorder has a span in a new trace', () {
      final ctx = RequestContext(requestId: const RequestId('req_2'), endpoint: _endpoint);
      expect(ctx.trace.traceId, hasLength(32));
      expect(ctx.outboundHeaders(requestId: true)['x-request-id'], 'req_2');
    });
  });

  group('the effect context', () {
    group('with a traceparent, a tracestate and a deadline', () {
      final ctx = EffectContext(
        effectId: const EffectId('eff_1'),
        type: 'Called',
        requestId: const RequestId('req_1'),
        recordedAt: _start,
        traceparent: _caller.traceparent,
        tracestate: 'vendor=abc',
        deadline: _start.add(const Duration(seconds: 1)),
      );

      test('trace comes from the traceparent and the tracestate', () {
        expect(ctx.trace, SpanContext(_caller.traceId, _caller.spanId, tracestate: 'vendor=abc'));
      });

      test('outboundHeaders gives the trace, the tracestate and the request id', () {
        final headers = ctx.outboundHeaders(requestId: true);
        expect(_traceparent.firstMatch(headers['traceparent']!)![1], _caller.traceId);
        expect((headers['tracestate'], headers['x-request-id']), ('vendor=abc', 'req_1'));
      });

      test('timeLeft comes from the deadline', () {
        expect(ctx.timeLeft(clock: MkClock(_start)), const Duration(milliseconds: 750));
      });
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
    group('an attempt of the runner', () {
      late JobContext ctx;
      late Span span;
      setUp(() async {
        final contexts = <JobContext>[];
        final spans = _Spans();
        await JobRunner.of(_jobApp(contexts, spans), clock: MkClock(_start)).attempt(
          QueuedJob(jobId: const JobId('job_1'), name: 'Run', input: 'a', enqueuedAt: _start, dueAt: _start),
        );
        ctx = contexts.single;
        span = spans.spans.single;
      });

      test('gets the span that it exports', () {
        expect((ctx.trace.traceId, ctx.trace.spanId), (span.traceId, span.spanId));
      });

      test('gives the trace and the id of the job to outboundHeaders', () {
        final headers = ctx.outboundHeaders(requestId: true);
        expect(_traceparent.firstMatch(headers['traceparent']!)![1], span.traceId);
        expect(headers['x-request-id'], 'job_1');
      });

      test('gives the time to the deadline of the job', () {
        expect(ctx.timeLeft(margin: .zero), ctx.deadline.difference(_start));
      });
    });
  });
}
