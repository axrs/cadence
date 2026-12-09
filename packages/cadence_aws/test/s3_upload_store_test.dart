import 'dart:math';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_test/uploads.dart';
import 'package:cadence_uploads/cadence_uploads.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';

const keys = AwsCredentials(accessKeyId: 'AKIDLOCAL', secretAccessKey: 'localsecretkey');

final bytes = List.generate(300, (i) => i % 256);

Upload upload(String id, {String? sha256, int? size}) => Upload(
  id: UploadId(id),
  purpose: 'avatar',
  subject: 'ann',
  contentType: 'image/png',
  size: size ?? bytes.length,
  sha256: sha256,
  createdAt: DateTime.utc(2026, 12, 9),
  expiresAt: DateTime.utc(2026, 12, 10),
);

/// Sends [body] to the URL of the [ticket], as a client of the app does. Gives the status.
Future<int> put(UploadTicket ticket, List<int> body, {Map<String, String> headers = const {}}) async {
  final http = emulatorHttp();
  try {
    final request = await http.openUrl(ticket.method, ticket.url);
    for (final MapEntry(:key, :value) in {...ticket.headers, ...headers}.entries) {
      request.headers.set(key, value);
    }
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  } finally {
    http.close(force: true);
  }
}

/// An `S3UploadStore` on a new bucket of the emulator, in the conformance suite. A send is a `PUT` to the URL of
/// the ticket.
final class S3UploadStoreUnderTest implements UploadStoreUnderTest {
  S3UploadStoreUnderTest._(this._client, this.store);

  /// Makes a store on a new bucket.
  static Future<S3UploadStoreUnderTest> create() async {
    final client = emulatorS3();
    final bucket = 'cadence-${Random().nextInt(1 << 30)}';
    expect(await client.send(bucket, '', method: 'PUT'), isPass());
    return S3UploadStoreUnderTest._(client, S3UploadStore(client: client, bucket: bucket, prefix: 'shop/'));
  }

  final S3Client _client;

  @override
  final S3UploadStore store;

  @override
  Future<void> send(UploadTicket ticket, List<int> bytes) async => expect(await put(ticket, bytes), 200);

  @override
  Future<void> close() async => _client.close();
}

void main() {
  // The function `runUploadStoreConformance` declares the tests of the group.
  // ignore: avoid-empty-test-groups
  group('on the emulator', skip: noEmulator, () {
    useEmulator();
    runUploadStoreConformance('S3UploadStore', S3UploadStoreUnderTest.create);
  });

  test('the URL of an object is path style for a local server, and virtual-host style for AWS', () {
    final aws = S3Client(
      signer: const SigV4(keys, region: 'eu-west-1', service: 's3'),
      endpoint: Uri.parse('https://s3.eu-west-1.amazonaws.com'),
    );
    expect(
      '${aws.objectUri('shop', 'pending/upl_1').valueOrNull}',
      'https://shop.s3.eu-west-1.amazonaws.com/pending/upl_1',
    );
    final local = S3Client(
      signer: const SigV4(keys, region: 'us-east-1', service: 's3'),
      endpoint: Uri.parse('http://localhost:8333'),
      pathStyle: true,
    );
    expect('${local.objectUri('shop', 'pending/upl_1').valueOrNull}', 'http://localhost:8333/shop/pending/upl_1');
  });

  group('a key with a dot segment', () {
    late S3Client local;
    setUp(() {
      local = S3Client(
        signer: const SigV4(keys, region: 'us-east-1', service: 's3'),
        endpoint: Uri.parse('http://127.0.0.1:9'),
        pathStyle: true,
      );
    });
    tearDown(() => local.close());

    for (final key in ['avatars/42/../../../private-bucket/payroll.csv', 'users/42/../43/a.png', './a', '..', 'a/.']) {
      test('$key gives a Fail, and the client sends nothing and signs nothing', () async {
        expect(local.objectUri('public-bucket', key).issuesOrNull?.first.code, 'cadence.invalid_format');
        expect(
          local.presign('public-bucket', key, method: 'GET', expires: const Duration(minutes: 1)).issuesOrNull,
          isNotNull,
        );
        expect(
          (await local.send('public-bucket', key, method: 'GET')).issuesOrNull?.first.code,
          'cadence.invalid_format',
        );
      });
    }

    test('a dot in a segment is not a dot segment', () {
      expect(local.objectUri('shop', 'a/..b/c.d/...').valueOrNull?.path, '/shop/a/..b/c.d/...');
    });
  });

  group('S3UploadStore', skip: noEmulator, () {
    useEmulator();
    late S3Client client;
    late String bucket;
    late S3UploadStore store;

    setUp(() async {
      client = emulatorS3();
      bucket = 'cadence-${Random().nextInt(1 << 30)}';
      expect(await client.send(bucket, '', method: 'PUT'), isPass());
      store = S3UploadStore(client: client, bucket: bucket, prefix: 'shop/');
    });

    tearDown(() => client.close());

    test('the client sends the bytes to the presigned URL, and the store moves them to the object key', () async {
      final ticket = (await store.open(
        upload('upl_1'),
        expiresAt: DateTime.now().add(const Duration(minutes: 15)),
      )).valueOrNull!;
      expect(ticket.url.path, '/$bucket/shop/pending/upl_1');
      expect(ticket.url.queryParameters['X-Amz-SignedHeaders'], 'content-length;content-type;host');
      expect(await put(ticket, bytes), 200);
      expect(await store.received(const UploadId('upl_1')), isPass(true));
      final stored = await client.send(bucket, store.objectKey(const UploadId('upl_1')), method: 'GET');
      expect(stored.valueOrNull!.bytes, bytes);
    });

    test('a second PUT to the URL after received does not change the bytes of the upload', () async {
      final ticket = (await store.open(
        upload('upl_9'),
        expiresAt: DateTime.now().add(const Duration(minutes: 15)),
      )).valueOrNull!;
      expect(await put(ticket, bytes), 200);
      expect(await store.received(const UploadId('upl_9')), isPass(true));
      final other = List.generate(bytes.length, (i) => 255 - i % 256);
      expect(await put(ticket, other), 200, reason: 'S3 accepts a presigned URL until it expires');
      expect(await store.received(const UploadId('upl_9')), isPass(true));
      final stored = await client.send(bucket, store.objectKey(const UploadId('upl_9')), method: 'GET');
      expect(stored.valueOrNull!.bytes, bytes);
    });

    test('S3 refuses a different content type and a different size', () async {
      final ticket = (await store.open(
        upload('upl_2'),
        expiresAt: DateTime.now().add(const Duration(minutes: 15)),
      )).valueOrNull!;
      expect(await put(ticket, bytes, headers: {'content-type': 'image/jpeg'}), 403);
      expect(await put(ticket, [...bytes, 1]), 403);
      expect(await store.received(const UploadId('upl_2')), isPass(false));
    });

    test('an expired URL is refused', () async {
      final ticket = (await store.open(
        upload('upl_3'),
        expiresAt: DateTime.now().add(const Duration(seconds: 1)),
      )).valueOrNull!;
      expect(ticket.url.queryParameters['X-Amz-Expires'], '1');
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(await put(ticket, bytes), 403);
    });

    test('a wrong secret is refused', () async {
      final wrong = S3UploadStore(
        client: emulatorS3(
          keys: AwsCredentials(accessKeyId: emulatorKeys.accessKeyId, secretAccessKey: 'wrong'),
        ),
        bucket: bucket,
      );
      expect(await wrong.save(upload('upl_4')), isFail(hasIssue(code: 'cadence.upstream_failed')));
    });

    test('the checksum of a ticket goes in a signed header, and S3 refuses other bytes', () async {
      final digest = sha256.convert(bytes).toString();
      final ticket = (await store.open(
        upload('upl_5', sha256: digest),
        expiresAt: DateTime.now().add(const Duration(minutes: 15)),
      )).valueOrNull!;
      expect(ticket.headers, contains('x-amz-checksum-sha256'));
      expect(ticket.url.queryParameters['X-Amz-SignedHeaders'], contains('x-amz-checksum-sha256'));
      final wrong = List.filled(bytes.length, 7);
      expect(await put(ticket, wrong), 400, reason: 'S3 checks the bytes against the signed checksum');
      expect(await store.received(const UploadId('upl_5')), isPass(false));
      expect(await put(ticket, bytes), 200);
      expect(await store.received(const UploadId('upl_5')), isPass(true));
    });
  });
}
