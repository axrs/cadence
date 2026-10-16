# cadence_uploads

Upload tickets for cadence: a large file goes straight to storage, not through the service.

Status: **pre-release**.

```dart
final uploads = Uploads<ShopDeps>(
  store: (deps) => deps.uploads,
  purposes: UploadPurposes({
    'product-image': UploadPurpose(types: {'image/png', 'image/jpeg'}, maxBytes: 20 << 20),
    'refund-evidence': UploadPurpose(types: {'image/*', 'application/pdf'}, maxBytes: 10 << 20, hold: true),
  }),
);

App.build(routes: [...shopRoutes, ...uploads.routes], …);

// In a handler, inside the unit of work of the request:
final claimed = await uploads.claim(deps, incoming.uploadId,
    purpose: 'product-image', subject: ctx.identity!.subject, at: IssuePath.body / 'uploadId');
```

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

```dart
final store = (await LocalDiskUploadStore.create(
  directory: Platform.environment['SHOP_UPLOAD_DIR'] ?? '.cadence/uploads',
  secret: uploadSecret, // 32 random bytes or more
  baseUrl: Uri.parse('http://localhost:8080'),
)).valueOrNull!;

App.build(routes: [...shopRoutes, ...uploads.routes, store.route()], interceptors: [store.interceptor()], …);
```

Only the user of the process can open the data of the store. On POSIX, its directories have the mode `0700` and
its files `0600`. On Windows, its directories give full control to that user only, with no inherited rule.

## Clients and tests

cadence has no upload client. The ticket flow is plain HTTP, so each app gives its own client:

1. `POST /uploads` with the purpose, the content type and the size. The answer is a ticket.
2. Send the bytes to the `url` of the ticket, with its `method` and its `headers`.
3. `POST /uploads/{uploadId}/complete`, then `GET /uploads/{uploadId}` until the state is `ready` or `rejected`.
4. Send the `uploadId` in the request that claims the upload.

For a test of a handler, use `MkUploadStore` from `package:cadence_uploads/testing.dart`. A test drives the state
of each upload with `complete`, `markReady` and `reject`.
