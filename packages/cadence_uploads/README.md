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
