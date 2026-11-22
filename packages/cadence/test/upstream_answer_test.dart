import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// Answers with the issue that the id of the path names.
final class _Answer extends ActionHandler<String> {
  const _Answer();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.fail(switch (incoming) {
    'wait' => const UpstreamUnavailable('rates', retryAfter: Duration(milliseconds: 29500)),
    'down' => const UpstreamUnavailable('rates'),
    _ => const UpstreamFailed('rates', upstreamStatus: 500),
  });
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
  issues: {UpstreamUnavailable.info, UpstreamFailed.info},
);

final _now = DateTime.utc(2026, 12, 13, 10);

void main() {
  final clock = MkClock(_now);

  group('upstreamIssueOf', () {
    test('a 2xx passes, and 429 and 503 give UpstreamUnavailable with the wait', () {
      expect(upstreamIssueOf('rates', 200), isNull);
      expect(upstreamIssueOf('rates', 204), isNull);
      for (final status in [429, 503]) {
        final kind = upstreamIssueOf('rates', status, retryAfter: '30');
        expect(kind, isA<UpstreamUnavailable>());
        expect((kind! as UpstreamUnavailable).retryAfter, const Duration(seconds: 30));
        expect(kind.params, {'service': 'rates', 'retryAfter': 30});
      }
      expect((upstreamIssueOf('rates', 503)! as UpstreamUnavailable).retryAfter, isNull);
    });

    test('another status gives UpstreamFailed with the status, unless the app accepts it', () {
      for (final status in [500, 502, 504, 404, 400, 302, 99]) {
        expect(upstreamIssueOf('rates', status)?.params, {'service': 'rates', 'upstreamStatus': status});
      }
      expect(upstreamIssueOf('rates', 404, accept: {404, 409}), isNull);
      expect(upstreamIssueOf('rates', 503, accept: {503}), isNull);
    });
  });

  group('UpstreamAnswer.check', () {
    test('gives Pass with the status, or Fail with the issue', () {
      expect(UpstreamAnswer.check('rates', 201).valueOrNull, 201);
      expect(UpstreamAnswer.check('rates', 404, accept: {404}).valueOrNull, 404);
      expect(UpstreamAnswer.check('rates', 404).issuesOrNull, hasIssue(code: 'cadence.upstream_failed'));
      expect(
        UpstreamAnswer.check('rates', 429, retryAfter: 'Sun, 13 Dec 2026 10:01:00 GMT', clock: clock).issuesOrNull,
        hasIssue(code: 'cadence.upstream_unavailable', params: {'service': 'rates', 'retryAfter': 60}),
      );
    });
  });

  group('retryAfterOf', () {
    test('reads seconds and HTTP dates, and gives null for a value that is not correct', () {
      expect(retryAfterOf(' 120 '), const Duration(seconds: 120));
      expect(retryAfterOf('0'), Duration.zero);
      expect(retryAfterOf('Sun, 13 Dec 2026 10:00:30 GMT', clock: clock), const Duration(seconds: 30));
      expect(retryAfterOf('Sun, 13 Dec 2026 09:00:00 GMT', clock: clock), Duration.zero);
      expect(retryAfterOf(null), isNull);
      expect(retryAfterOf(''), isNull);
      expect(retryAfterOf('-5'), isNull);
      expect(retryAfterOf('1.5'), isNull);
      expect(retryAfterOf('1234567890'), isNull);
      expect(retryAfterOf('tomorrow'), isNull);
    });
  });

  group('the response', () {
    final app = MkApp<String>(
      routes: [Route.of(_endpoint, (_) => const _Answer())],
      dependencies: 'deps',
      work: const UnitOfWork.none(reason: 'a test of the upstream issues'),
    );

    test('UpstreamUnavailable gives 503 with Retry-After in whole seconds, rounded up', () async {
      final response = await app.send(MkRequest.get('/convert/wait'));
      expect(response.status, 503);
      expect(response.headers['retry-after'], '30');
      final down = await app.send(MkRequest.get('/convert/down'));
      expect(down.status, 503);
      expect(down.headers['retry-after'], isNull);
    });

    test('UpstreamFailed gives 502', () async {
      expect((await app.send(MkRequest.get('/convert/fail'))).status, 502);
    });
  });

  test('the job runner tries again after UpstreamUnavailable', () {
    expect(JobRunner.isRetryable(Issues.single(const UpstreamUnavailable('rates'))), isTrue);
  });
}
