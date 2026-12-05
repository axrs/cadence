import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/guides/uploads.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_uploads/cadence_uploads.dart';
import 'package:cadence_uploads/testing.dart';
import 'package:test/test.dart';

// #docregion test
void main() {
  late FakeUploadStore store;
  late MkApp<ProfileDeps> app;

  setUp(() {
    store = FakeUploadStore();
    app = MkApp(
      routes: profileRoutes,
      deps: (uploads: store, avatars: <String, String>{}),
      authenticator: MkAuthenticator.as('usr_ana'),
      work: const UnitOfWork.none(reason: 'the uploads are in memory'),
    );
  });

  Future<String> ticket(String purpose) async {
    final res = await app.send(
      MkRequest.post('/uploads', data: {'purpose': purpose, 'contentType': 'image/png', 'size': 1200}),
    );
    expect(res, hasStatus(201));
    return (res.data! as Map)['uploadId'] as String;
  }

  MkRequest avatar(String uploadId) => MkRequest.post('/me/avatar', data: {'uploadId': uploadId});

  test('a ticket, the bytes, complete, then one claim', () async {
    final id = await ticket('avatar');
    expect(await app.send(avatar(id)), hasIssue(code: 'cadence.upload_not_ready', pointer: '/body/uploadId'));

    store.complete(UploadId(id)); // The client sent the bytes to the URL of the ticket.
    expect(await app.send(MkRequest.post('/uploads/$id/complete')), hasData(containsPair('state', 'ready')));
    expect(await app.send(avatar(id)), hasStatus(204));
    expect(await app.send(avatar(id)), hasIssue(code: 'cadence.upload_already_claimed'));
  });

  test('a file too large for its purpose gets no ticket, and an upload of another purpose cannot be claimed', () async {
    final large = await app.send(
      MkRequest.post('/uploads', data: {'purpose': 'avatar', 'contentType': 'image/png', 'size': 50000000}),
    );
    expect(large, hasProblem(status: 422));
    final id = await ticket('evidence');
    store.markReady(UploadId(id));
    expect(await app.send(avatar(id)), hasIssue(code: 'cadence.upload_purpose_mismatch'));
  });

  localTest();
}
// #enddocregion test

// The local store makes its directory, and only the user of the process can open it.
void localTest() => test('the local store keeps its files in the directory of the operator', () async {
  final dir = Directory.systemTemp.createTempSync('uploads_guide_');
  addTearDown(() => dir.deleteSync(recursive: true));
  final path = '${dir.path}/profile';
  final created = await localUploads({'PROFILE_UPLOAD_DIR': path}, List.filled(32, 7));
  expect(created.valueOrNull, isNotNull);
  expect(Directory(path).existsSync(), isTrue);
});
