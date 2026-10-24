# A file upload with a ticket

Let a user send a receipt for an expense: the file goes to the storage with a ticket, not through a request of the
app, and a request of the app claims it one time. This page describes cadence 0.1, a pre-release. The code is in
[`examples/cookbook/upload_with_ticket`](../../examples/cookbook/upload_with_ticket).

## The problem

A file in the body of a request of the app holds a connection for a long time, and the app must check its size and
type after it reads the bytes. The user must not attach a file of an other user, a file that is not complete, or
the same file to two expenses.

## The solution

1. The client asks for a ticket: `POST /uploads` with the purpose, the content type and the size. The purpose
   refuses a type or a size that it does not allow, before a byte is sent.
2. The client sends the bytes to the URL of the ticket, with the method and the headers of the ticket.
3. The client calls `POST /uploads/:uploadId/complete`. The upload becomes `ready`.
4. The client names the upload in a request of the app: `POST /expenses/:expenseId/receipt`. The handler claims it.
   The claim checks the owner, the state and the purpose, and marks the upload as claimed.

## The code

The purpose and the routes of the ticket flow:

<!-- sample: ../../examples/cookbook/upload_with_ticket/lib/receipts.dart#purposes -->
```dart
/// The purpose of a receipt: a PDF or an image, 5 MB at most.
const receiptPurposes = UploadPurposes({
  'receipt': UploadPurpose(types: {'application/pdf', 'image/png', 'image/jpeg'}, maxBytes: 5 * 1024 * 1024),
});

/// The ticket flow: `POST /uploads`, `GET /uploads/:uploadId` and `POST /uploads/:uploadId/complete`.
final receiptUploads = Uploads<ReceiptsDeps>(store: (deps) => deps.uploads, purposes: receiptPurposes);
```

The handler of the app claims the upload:

<!-- sample: ../../examples/cookbook/upload_with_ticket/lib/receipts.dart#claim -->
```dart
/// Claims the upload as the receipt of the expense. The claim checks the owner, the state and the purpose.
final class AttachReceiptHandler extends ActionHandler<IncomingAttachReceipt> {
  /// Makes the handler.
  const AttachReceiptHandler(this.deps);

  /// The dependencies of the request.
  final ReceiptsDeps deps;

  @override
  Future<Reply> handle(IncomingAttachReceipt incoming, RequestContext ctx) async {
    final (expense, subject) = (_own(deps, incoming.expenseId, ctx), ctx.identity?.subject);
    if (expense == null || subject == null) return Reply.fail(NotFound('expense', incoming.expenseId));
    final claimed = await receiptUploads.claim(
      deps,
      incoming.uploadId,
      purpose: 'receipt',
      subject: subject,
      at: IssuePath.body / 'uploadId',
    );
    return Reply.from(claimed, (upload) {
      expense.receipt = upload.id;
      return Reply.ok(Expense.contract.of(expense));
    });
  }
}
```

The app adds the routes of the ticket flow. With the store on the local disk, it also adds the route and the
interceptor that take the bytes:

<!-- sample: ../../examples/cookbook/upload_with_ticket/lib/app.dart#app -->
```dart
/// Builds the app from the [root]. The function does no I/O.
///
/// If the root has a store on the local disk, the app also has its route and its interceptor, which take the
/// bytes of an upload. That route is for development only: `App.build` fails for it in production.
Checked<App<ReceiptsDeps, ReceiptsDeps>> buildReceiptsApp(
  ReceiptsDeps root, {
  Authenticator<ReceiptsDeps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build<ReceiptsDeps, ReceiptsDeps>(
  routes: [
    ...receiptUploads.routes,
    const Route<IncomingExpenseId, ReceiptsDeps>.of(getExpense, GetExpenseHandler.new),
    const Route<IncomingAttachReceipt, ReceiptsDeps>.of(attachReceipt, AttachReceiptHandler.new),
    if (root.local case final local?) local.route<ReceiptsDeps>(),
  ],
  root: root,
  interceptors: [if (root.local case final local?) local.interceptor<ReceiptsDeps>()],
  work: const UnitOfWork.none(reason: 'the expenses are in memory'),
  authenticator: auth ?? const LocalAuthenticator(),
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
);
```

On a server with no cloud storage, the operator chooses the directory of the uploads. The store makes the
directory, and only the user of the server process can open it: the mode is `0700` on POSIX, each file is `0600`,
and on Windows the directories give full control to that user only:

<!-- sample: ../../examples/cookbook/upload_with_ticket/lib/app.dart#local -->
```dart
/// Starts the recipe on `localhost:[port]`, with the uploads in the [directory] that the operator chooses.
///
/// The store makes the directory. Only the user of the process can open its files. The [secret] signs the URLs of
/// the tickets: give 32 random bytes or more. If the store or the app cannot start, the result is a `Fail`.
Future<Checked<ShelfServer>> startLocal({
  required String directory,
  required List<int> secret,
  required int port,
  StringSink? out,
}) async {
  final created = await LocalDiskUploadStore.create(
    directory: directory,
    secret: secret,
    baseUrl: Uri.parse('http://localhost:$port'),
  );
  return switch (created) {
    Pass(value: final store) => startShelf(
      () async => buildReceiptsApp(
        ReceiptsDeps(uploads: store, expenses: sampleExpenses(), local: store),
        security: const SecurityPolicy.strict(environment: Environment.local),
      ),
      port: port,
      out: out,
    ),
    Fail(:final issues) => Fail(issues),
  };
}
```

## The tests

`MkUploadStore` of `cadence_uploads/testing.dart` keeps the uploads in memory. `complete` and `markReady` act as
the client and the storage:

<!-- sample: ../../examples/cookbook/upload_with_ticket/test/receipts_test.dart#test -->
```dart
test('a receipt is ready only after its bytes, and an upload is claimed one time', () async {
  final ana = appAs('usr_ana');
  final id = await ticket(ana);
  expect(await ana.send(attach('exp_1', id)), hasIssue(code: 'cadence.upload_not_ready', pointer: '/body/uploadId'));

  store.complete(id); // The client sent the bytes to the URL of the ticket.
  expect(await ana.send(MkRequest.post('/uploads/$id/complete')), hasData(containsPair('state', 'ready')));
  expect(await ana.send(attach('exp_1', id)), hasData(containsPair('receipt', id)));
  expect(await ana.send(attach('exp_1', id)), hasIssue(code: 'cadence.upload_already_claimed'));
});
```

A second test runs the whole flow over HTTP, on a local server with the store on the local disk:

<!-- sample: ../../examples/cookbook/upload_with_ticket/test/local_server_test.dart#flow -->
```dart
test('a client gets a ticket, sends the bytes, completes the upload, and attaches it', () async {
  final folder = Directory.systemTemp.createTempSync('receipts_');
  addTearDown(() => folder.deleteSync(recursive: true));
  final free = await ServerSocket.bind('localhost', 0);
  final port = free.port;
  await free.close();
  final server = (await startLocal(
    directory: '${folder.path}/uploads',
    secret: List.filled(32, 7),
    port: port,
    out: StringBuffer(),
  )).valueOrNull!;
  addTearDown(server.stop);

  final api = Uri.parse('http://localhost:$port');
  const ana = {'authorization': 'Bearer local-ana'};
  final pdf = utf8.encode('%PDF-1.7 a receipt');

  final (created, ticket as Map) = await send(
    'POST',
    api.resolve('/uploads'),
    headers: ana,
    json: {'purpose': 'receipt', 'contentType': 'application/pdf', 'size': pdf.length},
  );
  expect(created, 201);
  final uploadId = ticket['uploadId'] as String;

  final (put, _) = await send(
    ticket['method'] as String,
    Uri.parse(ticket['url'] as String),
    headers: {
      for (final MapEntry(:key, :value) in (ticket['headers'] as Map).entries) key as String: value as String,
    },
    bytes: pdf,
  );
  expect(put, lessThan(300));

  final (_, completed as Map) = await send('POST', api.resolve('/uploads/$uploadId/complete'), headers: ana);
  expect(completed['state'], 'ready');

  final (attached, expense as Map) = await send(
    'POST',
    api.resolve('/expenses/exp_1/receipt'),
    headers: ana,
    json: {'uploadId': uploadId},
  );
  expect((attached, expense['receipt']), (200, uploadId));
});
```

The recipe also tests that a user cannot use the expense or the upload of an other user, that a file that is too
large or of an other type gets no ticket, and, on POSIX, the mode of the directory of the uploads.

## Variations

- **S3.** In production, use `S3UploadStore` of `cadence_aws`. The URL of the ticket is a presigned `PUT` that fixes
  the type, the length and, if the ticket has one, the checksum. The app does not take the bytes. See
  [running on AWS](../runtimes/aws.md).
- **A check of the content.** Give the purpose `hold: true`. A completed upload waits until the app calls
  `receiptUploads.accept` or `receiptUploads.reject`, for example after a scan.
- **A local server in production.** The route of the local store is for development only, and `App.build` fails
  for it in production. Use a store of a cloud storage for a production server.

