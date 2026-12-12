import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/memory_job_store.dart';

/// An event that goes through the outbox.
final class Indexed {
  const Indexed(this.key);
  final String key;

  static const contract = Contract<Indexed>(name: 'Indexed', schema: ObjectRule(_read), toData: _toData);

  static Checked<Indexed> _read(ObjectReader f) {
    final key = f.required('key', const TextRule(minLength: 1));
    return f.build(() => Indexed(key.value));
  }

  static Object? _toData(Indexed e) => {'key': e.key};
}

Object? _same(String value) => value;

const _command = Contract<String>(name: 'IncomingCommand', schema: TextRule(minLength: 1), toData: _same);

/// Records one outbox effect, or fails if its input is `fail`.
final class _Index extends JobHandler<String> {
  const _Index();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    if (job == 'fail') return Fail(Issues.single(const UpstreamFailed('search')));
    ctx.effects.record(Indexed(job));
    return const Pass(JobOutcome.done());
  }
}

const _reindex = Job<String, String>(name: 'Reindex', incoming: _command, create: _create);

JobHandler<String> _create(String _) => const _Index();

/// An export that keeps each span.
final class _Keep implements SpanExport {
  final spans = <Span>[];

  @override
  void record(Span span) => spans.add(span);
}

const _request = SpanContext('4bf92f3577b34da6a3ce929d0e0e4736', '00f067aa0ba902b7');
final _start = DateTime.utc(2026, 12, 8, 10);

void main() {
  group('SpanContext', () {
    test('traceparent and parse go both ways', () {
      expect(_request.traceparent, '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01');
      expect(SpanContext.tryParse(_request.traceparent), _request);
      expect(SpanContext.tryParse(' ${_request.traceparent} '), _request);
      expect('$_request', _request.traceparent);
    });

    for (final (name, text) in [
      ('no text', null),
      ('an empty text', ''),
      ('a text with no flags', '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7'),
      ('a trace id of zeros', '00-${'0' * 32}-00f067aa0ba902b7-01'),
      ('a span id of zeros', '00-4bf92f3577b34da6a3ce929d0e0e4736-${'0' * 16}-01'),
      ('an id in uppercase', '00-4BF92F3577B34DA6A3CE929D0E0E4736-00f067aa0ba902b7-01'),
      ('the version ff', 'ff-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01'),
      ('more fields in the version 00', '${_request.traceparent}-extra'),
      ('a higher version with bad flags', '01-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01x'),
    ]) {
      test('parse gives null for $name', () {
        expect(SpanContext.tryParse(text), isNull);
      });
    }

    for (final (name, text) in [
      ('with no more fields', '01-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01'),
      ('with more fields', '01-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01-extra'),
    ]) {
      test('parse reads the first fields of a higher version $name', () {
        expect(SpanContext.tryParse(text), _request);
      });
    }

    for (final (name, text, traceId) in [
      ('keeps a W3C id', _request.traceId, _request.traceId),
      (
        'converts an X-Ray header',
        'Root=1-5759e988-bd862e3fe1be46a994272793;Parent=53995c3f42cd8ad8;Sampled=1',
        '5759e988bd862e3fe1be46a994272793',
      ),
      ('converts an X-Ray id', '1-5759e988-bd862e3fe1be46a994272793', '5759e988bd862e3fe1be46a994272793'),
    ]) {
      test('traceIdOf $name', () {
        expect(SpanContext.traceIdOf(text), traceId);
      });
    }

    test('traceIdOf makes a new id for another text', () {
      expect(SpanContext.traceIdOf('trace_1'), matches(RegExp(r'^[0-9a-f]{32}$')));
    });

    test('of makes a new context with no trace id, and keeps a W3C trace id', () {
      final made = SpanContext.of(null);
      expect((made.traceId.length, made.spanId.length), (32, 16));
      expect(SpanContext.of(_request.traceId).traceId, _request.traceId);
    });

    test('the trace of a request has its span context from the start', () {
      final recorder = TraceRecorder(requestId: const RequestId('req_1'), traceId: _request.traceId);
      final trace = recorder.finish(status: 200, terminalNode: .isServiceAvailable);
      expect(trace.span, recorder.span);
      expect(trace.span.traceId, _request.traceId);
    });
  });

  group('the relay', () {
    late MkClock clock;
    late FakeOutboxStore outbox;
    late _Keep keep;
    late List<EffectContext> contexts;

    setUp(() {
      clock = MkClock(_start);
      outbox = FakeOutboxStore(clock: clock);
      keep = _Keep();
      contexts = [];
    });

    OutboxRelay<String, String> relay({bool fail = false}) => OutboxRelay<String, String>(
      root: 'deps',
      work: FakeUnitOfWork<String>(),
      outbox: (_) => outbox,
      clock: clock,
      spans: keep,
      effects: EffectRegistry<String>([
        EffectRoute.outbox<Indexed, String>(
          Indexed.contract,
          handle: (e, ctx, _) async {
            contexts.add(ctx);
            clock.advance(const Duration(milliseconds: 5));
            return fail ? Fail(Issues.single(const NotFound('index', id: 'a'))) : Checked.ok;
          },
        ),
      ]),
    );

    EffectEnvelope envelope({String? traceparent}) => EffectEnvelope(
      effectId: const EffectId('eff_1'),
      type: 'Indexed',
      data: {'key': 'a'},
      eager: false,
      requestId: const RequestId('req_1'),
      endpoint: 'CreateProduct',
      recordedAt: _start,
      traceparent: traceparent,
    );

    test('each delivery records a producer span with a link to the span of the request', () async {
      await outbox.append([envelope(traceparent: _request.traceparent)]);
      await relay().runOnce();
      final span = keep.spans.single;
      expect((span.name, span.kind, span.error), ('cadence.effect.deliver Indexed', SpanKind.producer, false));
      expect(span.end.difference(span.start), const Duration(milliseconds: 5));
      expect(span.attributes, {
        'cadence.effect': 'Indexed',
        'cadence.effect_id': 'eff_1',
        'cadence.attempt': 1,
        'cadence.request_id': 'req_1',
      });
      expect(span.links.map((link) => (link.traceId, link.spanId)), [(_request.traceId, _request.spanId)]);
      expect(span.traceId, isNot(_request.traceId));
      expect(contexts.single.traceparent, '00-${span.traceId}-${span.spanId}-01');
    });

    test('a failed delivery marks its span as an error, and an envelope with no traceparent has no link', () async {
      await outbox.append([envelope()]);
      await relay(fail: true).runOnce();
      final span = keep.spans.single;
      expect(span.error, isTrue);
      expect(span.links, isEmpty);
    });
  });

  group('the job runner', () {
    late FakeOutboxStore outbox;
    late _Keep keep;
    late JobRunner<String, String> runner;

    setUp(() {
      outbox = FakeOutboxStore();
      keep = _Keep();
      final app = App.build<String, String>(
        routes: const [],
        root: 'deps',
        work: FakeUnitOfWork<String>(),
        effects: EffectHandling(
          registry: EffectRegistry<String>([
            EffectRoute.outbox<Indexed, String>(Indexed.contract, handle: (e, ctx, _) async => Checked.ok),
          ]),
          outbox: (_) => outbox,
        ),
        jobs: Jobs(registry: JobRegistry([_reindex]), store: (_) => MemoryJobStore()),
        observability: Observability(
          logs: LogPolicy.json(write: (_) {}),
          spans: keep,
        ),
      ).valueOrNull!;
      runner = JobRunner.of(app, clock: MkClock(_start));
    });

    QueuedJob queued(String input, {String? traceparent}) => QueuedJob(
      jobId: const JobId('job_1'),
      name: 'Reindex',
      input: input,
      enqueuedAt: _start,
      dueAt: _start,
      requestId: const RequestId('req_1'),
      traceparent: traceparent,
    );

    test('each attempt records a consumer span with a link to the span that enqueued the job', () async {
      await runner.attempt(queued('a', traceparent: _request.traceparent), attempt: 2);
      final span = keep.spans.single;
      expect((span.name, span.kind, span.error), ('cadence.job Reindex', SpanKind.consumer, false));
      expect(span.attributes, {
        'cadence.job': 'Reindex',
        'cadence.job_id': 'job_1',
        'cadence.attempt': 2,
        'cadence.queue': 'standard',
        'cadence.request_id': 'req_1',
      });
      expect(span.links.map((link) => (link.traceId, link.spanId)), [(_request.traceId, _request.spanId)]);
      // The effects of the job link to the span of the job.
      expect(outbox.records.single.envelope.traceparent, '00-${span.traceId}-${span.spanId}-01');
    });

    test('a failed attempt marks its span as an error, with the codes of its issues', () async {
      await runner.attempt(queued('fail'));
      final span = keep.spans.single;
      expect(span.error, isTrue);
      expect(span.attributes['cadence.issue_codes'], ['cadence.upstream_failed']);
      expect(span.links, isEmpty);
    });

    test('a QueuedJob with another traceparent is not equal', () {
      expect(queued('a', traceparent: 'x'), isNot(queued('a', traceparent: 'y')));
      expect(queued('a', traceparent: 'x').hashCode, queued('a', traceparent: 'x').hashCode);
    });
  });
}
