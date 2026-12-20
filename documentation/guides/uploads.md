# Uploads and upload tickets

Take files from clients: a small file in the body of a request, or a large file that goes straight to storage
with a ticket and that a later request claims.

For a complete service that you can run, see the recipe
[A file upload with a ticket](../cookbook/upload-with-ticket.md).

## When to use it

| The file | Use |
|---|---|
| Small: under 5 MB, and not near the 6 MB limit of AWS Lambda | `multipart/form-data` in the request, read with the `FileUpload` rule of the contract |
| Large, or on Lambda | An upload ticket: the client sends the bytes to storage, not through the API |

This page is about tickets. For a small file, read the part with the `FileUpload` rule of the contract.
A browser sends an empty part with `filename=""` for a file input that the user did not fill. `MultipartCodec`
leaves that part out, so a nullable `UploadedFile?` field is `null`.

## The flow

1. The client asks for a ticket: `POST /uploads` with the purpose, the content type and the size.
2. The API checks the purpose and the caller, and gives `201` with the `uploadId`, a `url`, the `method` and the
   `headers` to send. The URL takes only that file, and expires after 15 minutes.
3. The client sends the bytes to the URL.
4. The storage tells the API, or the client calls `POST /uploads/{uploadId}/complete`. The upload becomes `ready`.
5. The client names the upload in a request of the app, for example `POST /me/avatar` with the `uploadId`. The
   handler claims the upload.

## Setup

Declare the purposes. A purpose stops a client from uploading a 2 GB video as an avatar:

<!-- sample: ../samples/lib/guides/uploads.dart#purposes -->
```dart
/// The purposes of the uploads. A purpose says which files a client can upload, and how large.
const purposes = UploadPurposes({
  'avatar': UploadPurpose(types: {'image/png', 'image/jpeg'}, maxBytes: 2 * 1024 * 1024),
  // The app checks the content of a held upload, then calls `uploads.accept` or `uploads.reject`.
  'evidence': UploadPurpose(types: {'image/*', 'application/pdf'}, maxBytes: 10 * 1024 * 1024, hold: true),
});

/// The ticket flow: `POST /uploads`, `GET /uploads/:uploadId` and `POST /uploads/:uploadId/complete`.
final uploads = Uploads<ProfileDeps>(store: (deps) => deps.uploads, purposes: purposes);
```

Add `uploads.routes` to the routes of the app. A handler claims an upload in its request:

<!-- sample: ../samples/lib/guides/uploads.dart#claim -->
```dart
/// Claims the upload for the avatar. The claim checks the owner, the state and the purpose of the upload.
final class SetAvatarHandler extends ActionHandler<IncomingSetAvatar> {
  /// Makes the handler.
  const SetAvatarHandler(this.deps);

  /// The dependencies of the request.
  final ProfileDeps deps;

  @override
  Future<Reply> handle(IncomingSetAvatar incoming, RequestContext ctx) async {
    final subject = ctx.identity!.subject;
    final claimed = await uploads.claim(
      UploadId(incoming.uploadId),
      deps,
      purpose: 'avatar',
      subject: subject,
      at: IssuePath.body / 'uploadId',
    );
    return Reply.from(claimed, (upload) {
      deps.avatars[subject] = upload.id;
      return const Reply.noContent();
    });
  }
}
```

The claim checks that the upload belongs to the caller, is `ready`, has the purpose, and was not claimed before.
Give `at:` the path of the field, so an issue points at it.

The store keeps the claim at once, outside the transaction. If the work of the request does not commit, for example
because a later step refuses the request, the engine sets the upload back to `ready`. Then the client can send the
request again, and the retry claims the upload.

## Storage

| Store | Package | Notes |
|---|---|---|
| `S3UploadStore` | `cadence_aws` | A presigned `PUT` that fixes the key, the type and the length, and the checksum if the client gives `sha256`. When the bytes are there, the store copies them to a key that the URL cannot write. The copy replaces the metadata: the object has the checked type, and no header that the uploader added |
| `LocalDiskUploadStore` | `cadence_uploads` | A directory on one machine, for development and tests. `App.build` refuses its route in production |
| `FakeUploadStore` | `cadence_uploads/testing.dart` | In memory, for tests |

A production server needs `S3UploadStore`, or an `UploadStore` of your own for another storage.

The operator chooses the directory of `LocalDiskUploadStore`, for example with an environment variable:

<!-- sample: ../samples/lib/guides/uploads.dart#local -->
```dart
/// Makes the upload store of a development server, in the directory that the operator chooses.
///
/// The store makes the directory. Only the user of the process can open its files. The [secret] signs the URLs
/// of the tickets: give 32 random bytes or more.
Future<Checked<LocalDiskUploadStore>> localUploads(Map<String, String> environment, List<int> secret) =>
    LocalDiskUploadStore.create(
      directory: environment['PROFILE_UPLOAD_DIR'] ?? '.cadence/uploads',
      secret: secret,
      baseUri: Uri.parse(environment['PUBLIC_URL'] ?? 'http://localhost:8080'),
    );
```

The store keeps `records/`, `objects/` and `tmp/` in that directory. Only the user of the server process can open
them: the mode is `0700` on POSIX, and on Windows the directories give full control to that user only, with no
inherited access rule. Give the app `store.route()` and `store.interceptor()`, which take the `PUT` of the bytes.

## Options

| `UploadPurpose` option | Default | What it does |
|---|---|---|
| `types` | Required | The media types, for example `image/png` or `image/*`. `image/*` does not accept `image/svg+xml`, because an SVG file can contain a script. Name it if the purpose accepts SVG, and serve the file with `Content-Disposition: attachment` or from another origin. The `contentType` of a request must be one media type: a list such as `image/x,text/html` gets `cadence.file_type_not_allowed`. The ticket keeps only the type and the subtype, for example `image/png` |
| `maxBytes` | Required | The largest file |
| `who` | Each authenticated caller | A check of the caller, for example a permission |
| `ttl` | 24 hours | After this time, an upload that nobody claimed expires |
| `hold` | `false` | The upload stays `pending` until the app calls `uploads.accept` or `uploads.reject` |

`Uploads(ticketTtl:)` sets the life of the URL of a ticket: 15 minutes by default. cadence does not check the
content of a file. Use `hold: true` and your own check, for example for malware.

For a held upload, `complete` also checks that the bytes came, and gives 409 if they did not. The store then moves
the bytes to `objectKey`, where the URL of the ticket cannot change them. Read the bytes from `objectKey` for your
check, not from the URL of the ticket. `uploads.accept` refuses an upload whose bytes did not come.

## Issues and statuses

| Issue | Status | When |
|---|---|---|
| `cadence.upload_not_found` | 400 | No such upload, it expired, or it belongs to another caller. Another caller does not get 403, so ids cannot be probed |
| `cadence.upload_not_ready` | 409 | The upload is pending or rejected |
| `cadence.upload_already_claimed` | 409 | A request claimed the upload before |
| `cadence.upload_purpose_mismatch` | 400 | The upload has another purpose |

A ticket request for a type or a size that the purpose does not accept gets 422.

## Tests

`FakeUploadStore` keeps the uploads in memory. `complete(id)` acts as the client that sent the bytes, and
`markReady(id)` skips to `ready`:

<!-- sample: ../samples/test/uploads_test.dart#test -->
```dart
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
```

Each store passes `runUploadStoreConformance` of `package:cadence_test/uploads.dart`. Run the suite on your own
store too: give it an `UploadStoreUnderTest` that sends the bytes to the URL of a ticket.

## Limits

- Resumable and multipart uploads of very large files are not in this version.
- The local disk store is for development on one machine. Its route is `devOnly`, so `App.build` gives a `Fail` if the
  environment is production.
- cadence has no scanner for malware.
