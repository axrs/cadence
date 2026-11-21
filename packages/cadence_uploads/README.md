# cadence_uploads

Upload tickets for cadence: a large file goes straight to storage, not through the service. This
package is part of cadence 0.1, a pre-release.

## What it does

- **`Uploads`.** The routes of the ticket flow, and `claim`, which gives an upload to a request of the app one
  time.
- **`UploadPurpose`.** What an upload can be for: the media types, the size, and whether a person must accept it.
- **`UploadStore`.** Keeps the uploads and makes the tickets. `S3UploadStore` of `cadence_aws` uses a bucket.
- **`LocalDiskUploadStore`.** A store for development, in a directory that the operator chooses, with files that
  only the user of the process can open.
- **Tests.** `FakeUploadStore` of `package:cadence_uploads/testing.dart` drives the state of each upload.

## Install

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```yaml
dependencies:
  cadence_uploads:
    path: ../cadence/packages/cadence_uploads
```

When the package is on pub.dev, use `dart pub add cadence_uploads`.

## Example

Declare what an upload can be for:

<!-- sample: ../../documentation/samples/lib/guides/uploads.dart#purposes -->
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

[example/README.md](example/README.md) has one more example. 

## The ticket flow

| Route | What it does |
|---|---|
| `POST /uploads` | Checks the purpose, the type and the size, and gives a ticket: a URL, a method and headers |
| `GET /uploads/{uploadId}` | Gives the state of an upload of the caller |
| `POST /uploads/{uploadId}/complete` | Makes the upload `ready` when the store has all bytes. A held purpose stays `pending` until `uploads.accept` or `uploads.reject` |

An upload belongs to the subject that asked for its ticket. The `uploadId` of an other subject gives
`cadence.upload_not_found`, so a client cannot probe the ids.

## The local disk store

`LocalDiskUploadStore` keeps the uploads in a directory that the operator of the server chooses. It is for
development: its route `PUT /_uploads/{uploadId}` is dev-only, and `App.build` refuses it in production.

<!-- sample: ../../documentation/samples/lib/packages/cadence_uploads.dart#local -->
```dart
final store = (await LocalDiskUploadStore.create(
  directory: Platform.environment['SHOP_UPLOAD_DIR'] ?? '.cadence/uploads',
  secret: uploadSecret, // 32 random bytes or more
  baseUrl: Uri.parse('http://localhost:8080'),
)).valueOrNull!;

final app = App.build(
  routes: [...shopRoutes, ...uploads.routes, store.route<ProfileDeps>()],
  root: (uploads: store, avatars: <String, String>{}),
  interceptors: [store.interceptor<ProfileDeps>()],
);
```

Only the user of the process can open the data of the store. On POSIX, its directories have the mode `0700` and
its files `0600`. On Windows, its directories give full control to that user only, with no inherited rule.

## Clients and tests

cadence has no upload client. The ticket flow is plain HTTP, so each app gives its own client:

1. `POST /uploads` with the purpose, the content type and the size. The answer is a ticket.
2. Send the bytes to the `url` of the ticket, with its `method` and its `headers`.
3. `POST /uploads/{uploadId}/complete`, then `GET /uploads/{uploadId}` until the state is `ready` or `rejected`.
4. Send the `uploadId` in the request that claims the upload.

For a test of a handler, use `FakeUploadStore` from `package:cadence_uploads/testing.dart`. A test drives the state
of each upload with `complete`, `markReady` and `reject`.

## Its place in the packages

- It depends on `cadence`, `cadence_contract` and `crypto`.
- `cadence_aws` has the store on S3.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Uploads](../../documentation/guides/uploads.md)
- [A file upload with a ticket](../../documentation/cookbook/upload-with-ticket.md)
