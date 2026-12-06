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
    for (final status in [200, 204]) {
      test('the status $status passes', () {
        expect(upstreamIssueOf('rates', status), isNull);
      });
    }

    for (final status in [429, 503]) {
      test('the status $status gives UpstreamUnavailable with the wait', () {
        final kind = upstreamIssueOf('rates', status, retryAfter: '30');
        expect((kind! as UpstreamUnavailable).retryAfter, const Duration(seconds: 30));
        expect(kind.params, {'service': 'rates', 'retryAfter': 30});
      });
    }

    test('the status 503 with no Retry-After gives no wait', () {
      expect((upstreamIssueOf('rates', 503)! as UpstreamUnavailable).retryAfter, isNull);
    });

    for (final status in [500, 502, 504, 404, 400, 302, 99]) {
      test('the status $status gives UpstreamFailed with the status', () {
        expect(upstreamIssueOf('rates', status)?.params, {'service': 'rates', 'upstreamStatus': status});
      });
    }

    test('a status that the app accepts passes', () {
      expect(upstreamIssueOf('rates', 404, accept: {404, 409}), isNull);
      expect(upstreamIssueOf('rates', 503, accept: {503}), isNull);
    });
  });

  group('UpstreamAnswer.check', () {
    test('gives Pass with a status that passes, or that the app accepts', () {
      expect(UpstreamAnswer.check('rates', 201).valueOrNull, 201);
      expect(UpstreamAnswer.check('rates', 404, accept: {404}).valueOrNull, 404);
    });

    test('gives Fail with the issue of another status', () {
      expect(UpstreamAnswer.check('rates', 404).issuesOrNull, hasIssue(code: 'cadence.upstream_failed'));
      expect(
        UpstreamAnswer.check('rates', 429, retryAfter: 'Sun, 13 Dec 2026 10:01:00 GMT', clock: clock).issuesOrNull,
        hasIssue(code: 'cadence.upstream_unavailable', params: {'service': 'rates', 'retryAfter': 60}),
      );
    });
  });

  group('retryAfterOf', () {
    for (final (value, wait) in [
      (' 120 ', const Duration(seconds: 120)),
      ('0', Duration.zero),
      ('Sun, 13 Dec 2026 10:00:30 GMT', const Duration(seconds: 30)),
      ('Sun, 13 Dec 2026 09:00:00 GMT', Duration.zero),
    ]) {
      test('reads "$value" as $wait', () {
        expect(retryAfterOf(value, clock: clock), wait);
      });
    }

    for (final value in [null, '', '-5', '1.5', '1234567890', 'tomorrow']) {
      test('gives null for "$value"', () {
        expect(retryAfterOf(value), isNull);
      });
    }
  });

  group('the response', () {
    final app = MkApp<String>(
      routes: [Route.of(_endpoint, (_) => const _Answer())],
      deps: 'deps',
      work: const UnitOfWork.none(reason: 'a test of the upstream issues'),
    );

    test('UpstreamUnavailable gives 503 with Retry-After in whole seconds, rounded up', () async {
      final response = await app.send(MkRequest.get('/convert/wait'));
      expect((response.status, response.headers['retry-after']), (503, '30'));
    });

    test('UpstreamUnavailable with no wait gives 503 with no Retry-After', () async {
      final down = await app.send(MkRequest.get('/convert/down'));
      expect((down.status, down.headers['retry-after']), (503, null));
    });

    test('UpstreamFailed gives 502', () async {
      expect((await app.send(MkRequest.get('/convert/fail'))).status, 502);
    });
  });

  test('the job runner tries again after UpstreamUnavailable', () {
    expect(JobRunner.isRetryable(Issues.single(const UpstreamUnavailable('rates'))), isTrue);
  });
}
