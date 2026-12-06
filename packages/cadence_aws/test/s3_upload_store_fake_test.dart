import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_test/uploads.dart';
import 'package:cadence_uploads/cadence_uploads.dart';
import 'package:test/test.dart';

const keys = AwsCredentials(accessKeyId: 'AKIDLOCAL', secretAccessKey: 'localsecretkey');

final bytes = List.generate(30, (i) => i);

Upload upload(String id) => Upload(
  id: UploadId(id),
  purpose: 'avatar',
  subject: 'ann',
  contentType: 'image/png',
  size: bytes.length,
  createdAt: DateTime.utc(2026, 12, 9),
  expiresAt: DateTime.utc(2026, 12, 10),
);

/// A small S3 on a local port: `GET`, `HEAD`, `PUT` with a copy and `If-Match`, and `DELETE`.
final class FakeS3 {
  FakeS3._(this._server) {
    _server.listen((request) => unawaited(_answer(request)));
  }

  static Future<FakeS3> start() async => FakeS3._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;

  /// The objects, by their path, for example `/b/pending/upl_1`.
  final objects = <String, List<int>>{};

  /// The version of each object. It is the ETag.
  final _versions = <String, int>{};

  /// The headers of the last copy.
  HttpHeaders? copyHeaders;

  /// If `true`, a copy answers `200` with an error in the body, and copies nothing.
  bool brokenCopy = false;

  Uri get url => Uri.parse('http://${_server.address.host}:${_server.port}');

  void putObject(String path, List<int> value) {
    objects[path] = value;
    _versions[path] = (_versions[path] ?? 0) + 1;
  }

  Future<void> _answer(HttpRequest request) async {
    final path = request.uri.path;
    final body = await request.fold(<int>[], (all, chunk) => all..addAll(chunk));
    final response = request.response;
    switch (request.method) {
      case 'GET' || 'HEAD':
        if (objects[path] case final value?) {
          response.headers
            ..set('etag', '"${_versions[path]}"')
            ..contentLength = value.length;
          if (request.method == 'GET') response.add(value);
        } else {
          response.statusCode = 404;
        }
      case 'PUT':
        if (request.headers.value('if-match') case final match? when match != '"${_versions[path]}"') {
          response.statusCode = 412;
        } else if (request.headers.value('x-amz-copy-source') case final source?) {
          copyHeaders = request.headers;
          if (brokenCopy) {
            response.write('<Error><Code>InternalError</Code></Error>');
          } else {
            putObject(path, objects[Uri.decodeFull(source)]!);
          }
        } else {
          putObject(path, body);
        }
      case 'DELETE':
        objects.remove(path);
        response.statusCode = 204;
    }
    await response.close();
  }

  Future<void> close() => _server.close(force: true);
}

/// An `S3UploadStore` on a new `FakeS3`, in the conformance suite. A send is a `PUT` to the URL of the ticket.
final class FakeS3UploadStoreUnderTest implements UploadStoreUnderTest {
  FakeS3UploadStoreUnderTest._(this._s3, this._client) : store = S3UploadStore(client: _client, bucket: 'b');

  /// Starts a new `FakeS3`, and makes a store on it.
  static Future<FakeS3UploadStoreUnderTest> create() async {
    final s3 = await FakeS3.start();
    return FakeS3UploadStoreUnderTest._(s3, _clientOf(s3));
  }

  final FakeS3 _s3;
  final S3Client _client;

  @override
  final S3UploadStore store;

  @override
  Future<void> send(UploadTicket ticket, List<int> bytes) async {
    final http = HttpClient();
    try {
      final request = await http.openUrl(ticket.method, ticket.url);
      request.add(bytes);
      await (await request.close()).drain<void>();
    } finally {
      http.close(force: true);
    }
  }

  @override
  Future<void> close() async {
    _client.close();
    await _s3.close();
  }
}

S3Client _clientOf(FakeS3 s3) => S3Client(
  signer: const SigV4(keys, region: 'us-east-1', service: 's3'),
  endpoint: s3.url,
  pathStyle: true,
);

void main() {
  runUploadStoreConformance('S3UploadStore on a FakeS3', FakeS3UploadStoreUnderTest.create);

  late FakeS3 s3;
  late S3Client client;
  late S3UploadStore store;

  setUp(() async {
    s3 = await FakeS3.start();
    client = _clientOf(s3);
    store = S3UploadStore(client: client, bucket: 'b');
  });

  tearDown(() async {
    client.close();
    await s3.close();
  });

  test('a copy that answers 200 with an error gives Fail, and the pending bytes stay', () async {
    s3
      ..putObject('/b/records/upl_1.json', utf8.encode(jsonEncode(UploadJson.toRecord(upload('upl_1')))))
      ..putObject('/b/pending/upl_1', bytes)
      ..brokenCopy = true;
    expect(await store.received(const UploadId('upl_1')), isFail(hasIssue(code: 'cadence.upstream_failed')));
    expect(s3.objects['/b/pending/upl_1'], bytes);
    s3.brokenCopy = false;
    expect(await store.received(const UploadId('upl_1')), isPass(true));
    expect(s3.objects['/b/objects/upl_1'], bytes);
    final headers = s3.copyHeaders!;
    expect(
      (headers.value('x-amz-metadata-directive'), headers.value('content-type')),
      ('REPLACE', 'image/png'),
    );
  });

  test('a record that is not JSON, or not a JSON object, gives Fail, and find does not throw', () async {
    s3
      ..putObject('/b/records/upl_2.json', utf8.encode('not json'))
      ..putObject('/b/records/upl_3.json', utf8.encode('[1]'));
    expect(await store.find(const UploadId('upl_2')), isFail(hasIssue(code: 'cadence.unexpected')));
    expect(await store.find(const UploadId('upl_3')), isFail(hasIssue(code: 'cadence.unexpected')));
  });
}
