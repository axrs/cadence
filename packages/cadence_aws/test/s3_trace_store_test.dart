import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';

StoredTrace stored(String requestId, {int status = 200}) => StoredTrace.of(
  DecisionTrace(
    requestId: RequestId(requestId),
    startedAt: DateTime.utc(2026, 12, 9, 12),
    duration: const Duration(milliseconds: 3),
    status: status,
    terminalNode: .isServiceAvailable,
    steps: const [],
  ),
).valueOrNull!;

List<String> ids(List<StoredTrace> traces) => [for (final trace in traces) trace.requestId];

void main() {
  group('S3TraceStore', skip: noEmulator, () {
    useEmulator();
    late S3Client client;
    late String bucket;
    late DateTime now;
    late S3TraceStore store;

    setUp(() async {
      client = emulatorS3();
      bucket = 'cadence-${Random().nextInt(1 << 30)}';
      expect(await client.send(bucket, '', method: 'PUT'), isPass());
      now = DateTime.utc(2026, 12, 9, 12);
      store = S3TraceStore(
        client: client,
        bucket: bucket,
        prefix: 'traces/',
        clock: () => now = now.add(const Duration(seconds: 1)),
      );
    });

    tearDown(() => client.close());

    test('an empty store has no recent traces', () async {
      expect(await store.recent(), isPass(isEmpty));
    });

    group('with three traces', () {
      setUp(() async {
        expect(await store.save(stored('req_1')), isPass());
        expect(await store.save(stored('req/2')), isPass());
        expect(await store.save(stored('req <3> & more')), isPass());
      });

      test('finds a trace by id', () async {
        expect((await store.find('req/2')).valueOrNull?.requestId, 'req/2');
        expect(await store.find('req_9'), isPass(isNull));
      });

      test('gives the recent traces first, to the limit', () async {
        expect(ids((await store.recent()).valueOrNull!), ['req <3> & more', 'req/2', 'req_1']);
        expect(ids((await store.recent(limit: 2)).valueOrNull!), ['req <3> & more', 'req/2']);
        expect(await store.recent(limit: 0), isPass(isEmpty));
      });
    });

    test('a trace with the same request id replaces the earlier trace and becomes the most recent', () async {
      await store.save(stored('req_1'));
      await store.save(stored('req_2'));
      await store.save(stored('req_1', status: 500));
      expect(ids((await store.recent()).valueOrNull!), ['req_1', 'req_2']);
      expect((await store.find('req_1')).valueOrNull?.status, 500);
      expect(await client.list(bucket, prefix: 'traces/recent/'), isPass(hasLength(2)));
    });

    test('an object that is not a trace is not in the result', () async {
      await store.save(stored('req_1'));
      await client.send(bucket, 'traces/recent/0000000000000-junk.json', method: 'PUT', body: 'not json'.codeUnits);
      expect(ids((await store.recent()).valueOrNull!), ['req_1']);
    });

    test('a bucket that is not there gives a Fail', () async {
      final missing = S3TraceStore(client: client, bucket: 'cadence-missing-${Random().nextInt(1 << 30)}');
      expect(await missing.recent(), isFail(hasIssue(code: 'cadence.upstream_failed')));
      expect(await missing.save(stored('req_1')), isFail(hasIssue(code: 'cadence.upstream_failed')));
    });
  });
}
