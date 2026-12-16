import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_uploads/cadence_uploads.dart';
import 'package:cadence_uploads/testing.dart';
import 'package:test/test.dart';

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
  late FakeUploadStore store;
  late MkClock clock;
  late Uploads<FakeUploadStore> uploads;

  MkApp<FakeUploadStore> appFor(String subject) =>
      MkApp<FakeUploadStore>(routes: uploads.routes, deps: store, authenticator: MkAuthenticator.as(subject));

  Future<String> ticket({String subject = 'ann', String purpose = 'product-image'}) async {
    final res = await appFor(subject).send(
      MkRequest.post('/uploads', data: {'purpose': purpose, 'contentType': 'image/png', 'size': 10}),
    );
    expect(res, hasStatus(201));
    return (res.data! as Map<String, Object?>)['uploadId']! as String;
  }

  setUp(() {
    store = FakeUploadStore();
    clock = MkClock(DateTime.utc(2026, 12, 9, 10));
    uploads = Uploads<FakeUploadStore>(store: (deps) => deps, purposes: purposes, clock: clock.now);
  });

  group('POST /uploads', () {
    group('with a ticket for a PNG of 10 bytes', () {
      late MkResponse res;
      late Map<String, Object?> data;
      late String id;
      setUp(() async {
        res = await appFor('ann').send(
          MkRequest.post(
            '/uploads',
            data: {'purpose': 'product-image', 'contentType': 'image/png', 'size': 10, 'sha256': 'ab' * 32},
          ),
        );
        data = res.data! as Map<String, Object?>;
        id = data['uploadId']! as String;
      });

      test('gives a narrow ticket at its location', () {
        expect(res, hasStatus(201));
        expect(id, matches(RegExp(r'^upl_[0-9a-f]{24}$')));
        expect(res, hasHeader('location', ['/uploads/$id']));
        expect(data, allOf(containsPair('expiresAt', '2026-12-09T10:15:00.000Z'), containsPair('maxBytes', 10)));
      });

      test('keeps a pending upload of the caller', () {
        final upload = store.uploads[id]!;
        expect((upload.subject, upload.state, upload.sha256), ('ann', UploadState.pending, 'ab' * 32));
        expect(upload.expiresAt, DateTime.utc(2026, 12, 10, 10));
      });
    });

    test('an unknown purpose gives an issue, and keeps no upload', () async {
      final unknown = await appFor('ann').send(
        MkRequest.post('/uploads', data: {'purpose': 'video', 'contentType': 'video/mp4', 'size': 10}),
      );
      expect(unknown, hasIssue(code: 'cadence.not_one_of', pointer: '/body/purpose'));
      expect(store.uploads, isEmpty);
    });

    test('a type that the purpose does not accept and a large size give both issues', () async {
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

    test('a type family with a star accepts each type of the family, except SVG', () {
      expect(purposes['evidence']!.accepts('image/webp; q=1'), isTrue);
      expect(purposes['evidence']!.accepts('text/plain'), isFalse);
      expect(purposes['evidence']!.accepts('image/svg+xml'), isFalse);
      expect(const UploadPurpose(types: {'image/svg+xml'}, maxBytes: 1000).accepts('IMAGE/SVG+XML'), isTrue);
    });

    for (final text in [
      'image/x,text/html',
      'image/x,image/svg+xml',
      'image/png;a=b,text/html',
      'image/png; a="b"',
      'image/png\r\nx: y',
      'image',
      'image/',
      '/png',
    ]) {
      test('${jsonEncode(text)} is not a media type, and no purpose accepts it', () {
        expect(mediaTypeOf(text), isNull);
        expect(purposes['evidence']!.accepts(text), isFalse);
      });
    }

    test('a media type is the type and the subtype in lower case, with no parameters', () {
      expect(mediaTypeOf(' Image/PNG ; Q=1 '), 'image/png');
    });

    test('the ticket keeps only the type and the subtype, so the store signs no other text', () async {
      final res = await appFor('ann').send(
        MkRequest.post('/uploads', data: {'purpose': 'evidence', 'contentType': 'IMAGE/PNG; q=1', 'size': 10}),
      );
      expect(res, hasStatus(201));
      expect(store.uploads.values.single.contentType, 'image/png');
      final list = await appFor('ann').send(
        MkRequest.post('/uploads', data: {'purpose': 'evidence', 'contentType': 'image/x,text/html', 'size': 10}),
      );
      expect(list, hasIssue(code: 'cadence.file_type_not_allowed', pointer: '/body/contentType'));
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

    test('a store that fails gives its own status, not 404, so the client can try again', () async {
      final id = await ticket();
      final failing = Uploads<UploadStore>(store: (deps) => deps, purposes: purposes, clock: clock.now);
      final app = MkApp<UploadStore>(
        routes: failing.routes,
        deps: _FailingFind(store),
        authenticator: MkAuthenticator.as('ann'),
      );
      final responses = [
        await app.send(MkRequest.get('/uploads/$id')),
        await app.send(MkRequest.post('/uploads/$id/complete')),
      ];
      expect(responses, everyElement(allOf(hasStatus(502), hasIssue(code: 'cadence.upstream_failed'))));
    });

    test('complete makes the upload ready only when the store has the bytes', () async {
      final id = await ticket();
      final early = await appFor('ann').send(MkRequest.post('/uploads/$id/complete'));
      expect(early, hasStatus(409));
      expect(early, hasIssue(code: 'cadence.upload_not_ready'));
      store.complete(UploadId(id));
      expect(
        await appFor('ann').send(MkRequest.post('/uploads/$id/complete')),
        hasData(containsPair('state', 'ready')),
      );
    });

    test('a held upload stays pending until the app accepts it', () async {
      final held = await ticket(purpose: 'evidence');
      store.complete(UploadId(held));
      final res = await appFor('ann').send(MkRequest.post('/uploads/$held/complete'));
      expect(res, hasData(containsPair('state', 'pending')));
      expect(await uploads.accept(UploadId(held), store), isPass());
      expect(store.uploads[held]!.state, UploadState.ready);
    });

    test('the app cannot reject an upload that it accepted', () async {
      final held = await ticket(purpose: 'evidence');
      store.complete(UploadId(held));
      await uploads.accept(UploadId(held), store);
      expect(
        await uploads.reject(UploadId(held), 'too late', store),
        isFail(hasIssue(code: 'cadence.upload_not_ready')),
      );
    });

    test('a rejected upload gives its reason', () async {
      final bad = await ticket(purpose: 'evidence');
      expect(await uploads.reject(UploadId(bad), 'malware', store), isPass());
      expect(await appFor('ann').send(MkRequest.get('/uploads/$bad')), hasData(containsPair('reason', 'malware')));
    });

    test('a held upload with no bytes gives 409 on complete, and the app cannot accept it', () async {
      final held = await ticket(purpose: 'evidence');
      final res = await appFor('ann').send(MkRequest.post('/uploads/$held/complete'));
      expect(res, hasStatus(409));
      expect(res, hasIssue(code: 'cadence.upload_not_ready'));
      expect(await uploads.accept(UploadId(held), store), isFail(hasIssue(code: 'cadence.upload_not_ready')));
      expect(store.uploads[held]!.state, UploadState.pending);
    });
  });

  group('claim', () {
    Future<String> ready({String purpose = 'product-image'}) async {
      final id = await ticket(purpose: purpose);
      store.markReady(UploadId(id));
      return id;
    }

    Future<Checked<Upload>> claim(String id, {String purpose = 'product-image', String subject = 'ann'}) =>
        uploads.claim(UploadId(id), store, purpose: purpose, subject: subject, at: IssuePath.body / 'uploadId');

    test('a request that claims and then fails releases the upload, so the retry claims it', () async {
      final id = await ready();
      final app = MkApp<FakeUploadStore>(
        routes: [_attach(uploads)],
        deps: store,
        authenticator: MkAuthenticator.as('ann'),
        work: FakeUnitOfWork<FakeUploadStore>(),
      );

      final failed = await app.send(MkRequest.post('/attach/$id/fail'));
      expect((failed.status, store.uploads[id]!.state), (409, UploadState.ready));

      final retried = await app.send(MkRequest.post('/attach/$id/pass'));
      expect((retried.status, store.uploads[id]!.state), (204, UploadState.claimed));
    });

    test('claims a ready upload one time', () async {
      final id = await ready();
      expect(await claim(id), isPass());
      expect(store.uploads[id]!.state, UploadState.claimed);
      expect(await claim(id), isFail(hasIssue(code: 'cadence.upload_already_claimed', pointer: '/body/uploadId')));
    });

    test('two claims at the same time: only one passes', () async {
      final id = await ready();
      final results = await Future.wait([claim(id), claim(id)]);
      expect(results.whereType<Pass<Upload>>(), hasLength(1));
      expect(
        results.whereType<Fail<Upload>>().single,
        isFail(hasIssue(code: 'cadence.upload_already_claimed', pointer: '/body/uploadId')),
      );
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

/// A store whose `find` fails, as an S3 store that does not answer.
final class _FailingFind implements UploadStore {
  _FailingFind(this.inner);

  final UploadStore inner;

  @override
  Future<Checked<UploadTicket>> open(Upload upload, {required DateTime expiresAt}) =>
      inner.open(upload, expiresAt: expiresAt);

  @override
  Future<Checked<Upload?>> find(String uploadId) async => Fail(Issues.single(const UpstreamFailed('s3')));

  @override
  Future<Checked<bool>> received(String uploadId) => inner.received(UploadId(uploadId));

  @override
  Future<Checked<void>> save(Upload upload, {UploadState? expected}) => inner.save(upload, expected: expected);
}

/// The route `POST /attach/:uploadId/:mode`. It claims the upload, then fails if the mode is `fail`.
Route<Object?, FakeUploadStore> _attach(Uploads<FakeUploadStore> uploads) => Route<_Attach, FakeUploadStore>.of(
  const Endpoint<_Attach>.post(
    '/attach/:uploadId/:mode',
    name: 'Attach',
    authentication: .required,
    idempotency: Idempotency.notApplicable(reason: 'a test route'),
    incoming: RequestContract<_Attach>(name: 'IncomingAttach', read: _readAttach),
    responses: {
      204: ResponseSpec.empty(),
      409: ResponseSpec.problem(issues: {Conflict.info}),
    },
  ),
  (FakeUploadStore deps) => _AttachHandler(uploads, deps),
);

typedef _Attach = ({String uploadId, String mode});

Checked<_Attach> _readAttach(RequestReader r) {
  final (id, mode) = (r.path('uploadId', const TextRule()), r.path('mode', const TextRule()));
  return r.build(() => (uploadId: id.value, mode: mode.value));
}

final class _AttachHandler extends ActionHandler<_Attach> {
  const _AttachHandler(this.uploads, this.deps);

  final Uploads<FakeUploadStore> uploads;
  final FakeUploadStore deps;

  @override
  Future<Reply> handle(_Attach incoming, RequestContext ctx) async {
    final claimed = await uploads.claim(UploadId(incoming.uploadId), deps, purpose: 'product-image', subject: 'ann');
    if (claimed case Fail(:final issues)) return Reply.fail(issues.first.kind);
    return incoming.mode == 'fail' ? Reply.fail(const Conflict()) : const Reply.noContent();
  }
}
