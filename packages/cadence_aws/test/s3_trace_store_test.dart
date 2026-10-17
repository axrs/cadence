import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The address of a local S3 server. If it is not set, the tests are skipped. See `s3_upload_store_test.dart`.
final s3Url = Platform.environment['CADENCE_S3_URL'];

StoredTrace stored(String requestId, {int status = 200}) => StoredTrace.of(
  DecisionTrace(
    requestId: requestId,
    startedAt: DateTime.utc(2026, 12, 9, 12),
    duration: const Duration(milliseconds: 3),
    status: status,
    terminalNode: Node.isServiceAvailable,
    steps: const [],
  ),
).valueOrNull!;

List<String> ids(List<StoredTrace> traces) => [for (final trace in traces) trace.requestId];

void main() {
  group('S3TraceStore', skip: s3Url == null ? 'set CADENCE_S3_URL to run' : null, () {
    late S3Client client;
    late String bucket;
    late DateTime now;
    late S3TraceStore store;

    setUp(() async {
      client = S3Client(
        signer: const SigV4(
          AwsCredentials(accessKeyId: 'AKIDLOCAL', secretAccessKey: 'localsecretkey'),
          region: 'us-east-1',
          service: 's3',
        ),
        endpoint: Uri.parse(s3Url!),
        pathStyle: true,
      );
      bucket = 'cadence-${Random().nextInt(1 << 30)}';
      expect(await client.send('PUT', bucket, ''), isPass());
      now = DateTime.utc(2026, 12, 9, 12);
      store = S3TraceStore(
        client: client,
        bucket: bucket,
        prefix: 'traces/',
        clock: () => now = now.add(const Duration(seconds: 1)),
      );
    });

    tearDown(() => client.close());

    test('keeps each trace, finds it by id, and gives the recent traces first', () async {
      expect(await store.recent(), isPass(isEmpty));
      for (final id in ['req_1', 'req/2', 'req <3> & more']) {
        expect(await store.put(stored(id)), isPass());
      }
      expect((await store.find('req/2')).valueOrNull?.requestId, 'req/2');
      expect(await store.find('req_9'), isPass(isNull));
      expect(ids((await store.recent()).valueOrNull!), ['req <3> & more', 'req/2', 'req_1']);
      expect(ids((await store.recent(limit: 2)).valueOrNull!), ['req <3> & more', 'req/2']);
      expect(await store.recent(limit: 0), isPass(isEmpty));
    });

    test('a trace with the same request id replaces the earlier trace and becomes the most recent', () async {
      await store.put(stored('req_1'));
      await store.put(stored('req_2'));
      await store.put(stored('req_1', status: 500));
      expect(ids((await store.recent()).valueOrNull!), ['req_1', 'req_2']);
      expect((await store.find('req_1')).valueOrNull?.status, 500);
      expect(await client.list(bucket, prefix: 'traces/recent/'), isPass(hasLength(2)));
    });

    test('an object that is not a trace is not in the result', () async {
      await store.put(stored('req_1'));
      await client.send('PUT', bucket, 'traces/recent/0000000000000-junk.json', body: 'not json'.codeUnits);
      expect(ids((await store.recent()).valueOrNull!), ['req_1']);
    });

    test('a bucket that is not there gives a Fail', () async {
      final missing = S3TraceStore(client: client, bucket: 'cadence-missing-${Random().nextInt(1 << 30)}');
      expect(await missing.recent(), isFail(hasIssue(code: 'cadence.upstream_failed')));
      // Do not test `put` here. SeaweedFS makes a missing bucket at the first `PUT` of an object, but S3 does not.
    });
  });
}
