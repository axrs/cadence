import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_uploads/cadence_uploads.dart';
import 'package:test/test.dart';

/// A store in memory. A test sets [complete] to tell that the bytes of an upload came.
final class MemoryStore implements UploadStore {
  final uploads = <String, Upload>{};
  final complete = <String>{};

  @override
  Future<Checked<UploadTicket>> open(Upload upload, {required DateTime expiresAt}) async {
    uploads[upload.id] = upload;
    return Pass(
      UploadTicket(
        uploadId: upload.id,
        url: Uri.parse('https://store.test/${upload.id}'),
        headers: {'content-type': upload.contentType},
        expiresAt: expiresAt,
        maxBytes: upload.size,
      ),
    );
  }

  @override
  Future<Checked<Upload?>> find(String uploadId) async => Pass(uploads[uploadId]);

  @override
  Future<Checked<bool>> received(String uploadId) async => Pass(complete.contains(uploadId));

  @override
  Future<Checked<void>> save(Upload upload) async {
    uploads[upload.id] = upload;
    return Checked.ok;
  }
}

final purposes = UploadPurposes({
  'product-image': const UploadPurpose(types: {'image/png', 'image/jpeg'}, maxBytes: 1000),
  'evidence': const UploadPurpose(types: {'image/*', 'application/pdf'}, maxBytes: 1000, hold: true),
  'staff-only': UploadPurpose(
    types: const {'text/plain'},
    maxBytes: 10,
    who: (ctx) => ctx.identity!.scopes.contains('staff') ? Checked.ok : Fail(Issues.single(const Forbidden())),
  ),
});

void main() {
  late MemoryStore store;
  late MkClock clock;
  late Uploads<MemoryStore> uploads;

  MkApp<MemoryStore> appFor(String subject) =>
      MkApp<MemoryStore>(routes: uploads.routes, dependencies: store, authenticator: MkAuthenticator.as(subject));

  Future<String> ticket({String subject = 'ann', String purpose = 'product-image'}) async {
    final res = await appFor(subject).send(
      MkRequest.post('/uploads', data: {'purpose': purpose, 'contentType': 'image/png', 'size': 10}),
    );
    expect(res, hasStatus(201));
    return (res.data! as Map<String, Object?>)['uploadId']! as String;
  }

  setUp(() {
    store = MemoryStore();
    clock = MkClock(DateTime.utc(2026, 12, 9, 10));
    uploads = Uploads<MemoryStore>(store: (deps) => deps, purposes: purposes, clock: clock.now);
  });

  group('POST /uploads', () {
    test('gives a narrow ticket, and keeps a pending upload of the caller', () async {
      final res = await appFor('ann').send(
        MkRequest.post(
          '/uploads',
          data: {'purpose': 'product-image', 'contentType': 'image/png', 'size': 10, 'sha256': 'ab' * 32},
        ),
      );
      expect(res, hasStatus(201));
      final data = res.data! as Map<String, Object?>;
      final id = data['uploadId']! as String;
      expect(id, matches(RegExp(r'^upl_[0-9a-f]{24}$')));
      expect(res, hasHeader('location', ['/uploads/$id']));
      expect(data, containsPair('expiresAt', '2026-12-09T10:15:00.000Z'));
      expect(data, containsPair('maxBytes', 10));
      final upload = store.uploads[id]!;
      expect((upload.subject, upload.state, upload.sha256), ('ann', UploadState.pending, 'ab' * 32));
      expect(upload.expiresAt, DateTime.utc(2026, 12, 10, 10));
    });

    test('an unknown purpose, a type that the purpose does not accept and a large size give issues', () async {
      final unknown = await appFor('ann').send(
        MkRequest.post('/uploads', data: {'purpose': 'video', 'contentType': 'video/mp4', 'size': 10}),
      );
      expect(unknown, hasIssue(code: 'cadence.not_one_of', pointer: '/body/purpose'));
      final wrong = await appFor('ann').send(
        MkRequest.post('/uploads', data: {'purpose': 'product-image', 'contentType': 'video/mp4', 'size': 5000}),
      );
      expect(
        wrong,
        hasOnlyIssues([
          hasIssue(code: 'cadence.file_type_not_allowed', pointer: '/body/contentType'),
          hasIssue(code: 'cadence.too_large', pointer: '/body/size'),
        ]),
      );
      expect(store.uploads, isEmpty);
    });

    test('a type family with a star accepts each type of the family', () {
      expect(purposes['evidence']!.accepts('image/webp; q=1'), isTrue);
      expect(purposes['evidence']!.accepts('text/plain'), isFalse);
    });

    test('the check of the purpose can refuse the caller', () async {
      final res = await appFor('ann').send(
        MkRequest.post('/uploads', data: {'purpose': 'staff-only', 'contentType': 'text/plain', 'size': 1}),
      );
      expect(res, hasStatus(403));
    });
  });

  group('GET /uploads/{uploadId} and POST /uploads/{uploadId}/complete', () {
    test('only the subject of the ticket sees the upload', () async {
      final id = await ticket();
      expect(await appFor('ann').send(MkRequest.get('/uploads/$id')), hasData(containsPair('state', 'pending')));
      final other = await appFor('bo').send(MkRequest.get('/uploads/$id'));
      expect(other, hasStatus(404));
      expect(other, hasIssue(code: 'cadence.upload_not_found', pointer: '/path/uploadId'));
    });

    test('complete makes the upload ready only when the store has the bytes', () async {
      final id = await ticket();
      final early = await appFor('ann').send(MkRequest.post('/uploads/$id/complete'));
      expect(early, hasStatus(409));
      expect(early, hasIssue(code: 'cadence.upload_not_ready'));
      store.complete.add(id);
      expect(
        await appFor('ann').send(MkRequest.post('/uploads/$id/complete')),
        hasData(containsPair('state', 'ready')),
      );
    });

    test('a held upload stays pending until the app accepts or rejects it', () async {
      final held = await ticket(purpose: 'evidence');
      store.complete.add(held);
      final res = await appFor('ann').send(MkRequest.post('/uploads/$held/complete'));
      expect(res, hasData(containsPair('state', 'pending')));
      expect(await uploads.accept(store, held), isPass());
      expect(store.uploads[held]!.state, UploadState.ready);
      expect(await uploads.reject(store, held, 'too late'), isFail(hasIssue(code: 'cadence.upload_not_ready')));

      final bad = await ticket(purpose: 'evidence');
      expect(await uploads.reject(store, bad, 'malware'), isPass());
      expect(await appFor('ann').send(MkRequest.get('/uploads/$bad')), hasData(containsPair('reason', 'malware')));
    });
  });

  group('claim', () {
    Future<String> ready({String purpose = 'product-image'}) async {
      final id = await ticket(purpose: purpose);
      store.uploads[id] = store.uploads[id]!.withState(UploadState.ready);
      return id;
    }

    Future<Checked<Upload>> claim(String id, {String purpose = 'product-image', String subject = 'ann'}) =>
        uploads.claim(store, id, purpose: purpose, subject: subject, at: IssuePath.body / 'uploadId');

    test('claims a ready upload one time', () async {
      final id = await ready();
      expect(await claim(id), isPass());
      expect(store.uploads[id]!.state, UploadState.claimed);
      expect(await claim(id), isFail(hasIssue(code: 'cadence.upload_already_claimed', pointer: '/body/uploadId')));
    });

    test('gives a not found for an other subject, an unknown id and an expired upload', () async {
      final id = await ready();
      expect(await claim(id, subject: 'bo'), isFail(hasIssue(code: 'cadence.upload_not_found')));
      expect(await claim('upl_none'), isFail(hasIssue(code: 'cadence.upload_not_found')));
      clock.advance(const Duration(hours: 25));
      expect(await claim(id), isFail(hasIssue(code: 'cadence.upload_not_found')));
    });

    test('a different purpose and a pending upload cannot be claimed', () async {
      final id = await ready();
      expect(
        await claim(id, purpose: 'evidence'),
        isFail(
          hasIssue(
            code: 'cadence.upload_purpose_mismatch',
            params: {'expected': 'evidence', 'received': 'product-image'},
          ),
        ),
      );
      final pending = await ticket();
      expect(await claim(pending), isFail(hasIssue(code: 'cadence.upload_not_ready')));
    });
  });
}
