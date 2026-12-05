import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_uploads/cadence_uploads.dart';
import 'package:cadence_uploads/testing.dart';
import 'package:cookbook_upload_with_ticket/app.dart';
import 'package:cookbook_upload_with_ticket/receipts.dart';
import 'package:test/test.dart';

void main() {
  late FakeUploadStore store;
  late ReceiptsDeps deps;

  MkApp<ReceiptsDeps> appAs(String subject) => MkApp(
    routes: buildReceiptsApp(deps).valueOrNull!.routes,
    deps: deps,
    authenticator: MkAuthenticator.as(subject),
    work: const UnitOfWork.none(reason: 'the expenses are in memory'),
  );

  setUp(() {
    store = FakeUploadStore();
    deps = ReceiptsDeps(uploads: store, expenses: sampleExpenses());
  });

  Future<String> ticket(MkApp<ReceiptsDeps> app) async {
    final res = await app.send(
      MkRequest.post('/uploads', data: {'purpose': 'receipt', 'contentType': 'application/pdf', 'size': 900}),
    );
    expect(res, hasStatus(201));
    return (res.data! as Map)['uploadId'] as String;
  }

  MkRequest attach(String expenseId, String uploadId) =>
      MkRequest.post('/expenses/$expenseId/receipt', data: {'uploadId': uploadId});

  // #docregion test
  test('a receipt is ready only after its bytes, and an upload is claimed one time', () async {
    final ana = appAs('usr_ana');
    final id = await ticket(ana);
    expect(await ana.send(attach('exp_1', id)), hasIssue(code: 'cadence.upload_not_ready', pointer: '/body/uploadId'));

    store.complete(UploadId(id)); // The client sent the bytes to the URL of the ticket.
    expect(await ana.send(MkRequest.post('/uploads/$id/complete')), hasData(containsPair('state', 'ready')));
    expect(await ana.send(attach('exp_1', id)), hasData(containsPair('receipt', id)));
    expect(await ana.send(attach('exp_1', id)), hasIssue(code: 'cadence.upload_already_claimed'));
  });
  // #enddocregion test

  test('a user cannot attach a receipt to the expense of an other user', () async {
    final ben = appAs('usr_ben');
    final id = await ticket(ben);
    store.markReady(UploadId(id));
    expect(await ben.send(attach('exp_1', id)), hasIssue(code: 'cadence.not_found'));
  });

  test('a user cannot claim the upload of an other user, and cannot know that it exists', () async {
    final id = await ticket(appAs('usr_ben'));
    store.markReady(UploadId(id));
    expect(await appAs('usr_ana').send(attach('exp_1', id)), hasIssue(code: 'cadence.upload_not_found'));
  });

  test('a file that is too large or of an other type gets no ticket', () async {
    final ana = appAs('usr_ana');
    final large = await ana.send(
      MkRequest.post('/uploads', data: {'purpose': 'receipt', 'contentType': 'application/pdf', 'size': 6000000}),
    );
    expect(large, hasProblem(status: 422));
    final zip = await ana.send(
      MkRequest.post('/uploads', data: {'purpose': 'receipt', 'contentType': 'application/zip', 'size': 900}),
    );
    expect(zip, hasProblem(status: 422));
  });
}
