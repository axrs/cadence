/// The expenses of the recipe, and the endpoint that attaches a receipt to an expense.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_uploads/cadence_uploads.dart';

/// An expense of a user. [receipt] is the id of the claimed upload, or `null`.
final class Expense {
  /// Makes the expense.
  Expense({required this.id, required this.owner, required this.title, this.receipt});

  /// The public id, for example `exp_1`.
  final String id;

  /// The subject of the user who owns the expense.
  final String owner;

  /// The title.
  final String title;

  /// The id of the upload of the receipt, or `null`.
  String? receipt;

  /// The contract of an expense in a response.
  static const contract = Contract<Expense>(name: 'Expense', schema: ObjectRule(_read), toData: _toData);

  static Checked<Expense> _read(ObjectReader f) {
    final id = f.required('id', const Described(TextRule(), 'The public id of the expense.'));
    final title = f.required('title', const Described(TextRule(), 'The title of the expense.'));
    final receipt = f.nullable('receipt', const Described(TextRule(), 'The upload of the receipt, or null.'));
    return f.build(() => Expense(id: id.value, owner: '', title: title.value, receipt: receipt.value));
  }

  static Object? _toData(Expense expense) => {'id': expense.id, 'title': expense.title, 'receipt': expense.receipt};
}

/// The dependencies of the recipe.
final class ReceiptsDeps {
  /// Makes the dependencies.
  const ReceiptsDeps({required this.uploads, required this.expenses, this.local});

  /// The upload store.
  final UploadStore uploads;

  /// The expenses by id.
  final Map<String, Expense> expenses;

  /// The store on the local disk, if [uploads] is that store. Its route takes the bytes of an upload.
  final LocalDiskUploadStore? local;
}

// #docregion purposes
/// The purpose of a receipt: a PDF or an image, 5 MB at most.
const receiptPurposes = UploadPurposes({
  'receipt': UploadPurpose(types: {'application/pdf', 'image/png', 'image/jpeg'}, maxBytes: 5 * 1024 * 1024),
});

/// The ticket flow: `POST /uploads`, `GET /uploads/:uploadId` and `POST /uploads/:uploadId/complete`.
final receiptUploads = Uploads<ReceiptsDeps>(store: (deps) => deps.uploads, purposes: receiptPurposes);
// #enddocregion purposes

/// The path of an expense.
final class IncomingExpenseId {
  /// Makes the request.
  const IncomingExpenseId(this.expenseId);

  /// The id of the expense, from the path.
  final String expenseId;

  /// The contract of `GET /expenses/:expenseId`.
  static const contract = RequestContract<IncomingExpenseId>(name: 'IncomingGetExpense', read: _read);

  static Checked<IncomingExpenseId> _read(RequestReader r) {
    final expenseId = r.path('expenseId', const Described(TextRule(maxLength: 40), 'The id of the expense.'));
    return r.build(() => IncomingExpenseId(expenseId.value));
  }
}

/// A request that attaches an upload to an expense.
final class IncomingAttachReceipt {
  /// Makes the request.
  const IncomingAttachReceipt(this.expenseId, this.uploadId);

  /// The id of the expense, from the path.
  final String expenseId;

  /// The id of the ready upload, from the body.
  final String uploadId;

  /// The contract of the request.
  static const contract = RequestContract<IncomingAttachReceipt>(
    name: 'IncomingAttachReceipt',
    read: _read,
    body: .required,
  );

  static Checked<IncomingAttachReceipt> _read(RequestReader r) {
    final expenseId = r.path('expenseId', const Described(TextRule(maxLength: 40), 'The id of the expense.'));
    final uploadId = r.body(const ObjectRule<String>(_uploadId));
    return r.build(() => IncomingAttachReceipt(expenseId.value, uploadId.value));
  }

  static Checked<String> _uploadId(ObjectReader f) {
    final id = f.required('uploadId', const Described(TextRule(minLength: 1, maxLength: 100), 'The ready upload.'));
    return f.build(() => id.value);
  }
}

/// `GET /expenses/:expenseId`: an expense of the caller.
const getExpense = Endpoint<IncomingExpenseId>.get(
  '/expenses/:expenseId',
  name: 'GetExpense',
  incoming: IncomingExpenseId.contract,
  authentication: .required,
  description: 'Get an expense of the caller.',
  responses: {200: ResponseSpec.of(Expense.contract)},
  issues: {NotFound.info},
);

/// `POST /expenses/:expenseId/receipt`: attaches a ready upload to an expense of the caller.
const attachReceipt = Endpoint<IncomingAttachReceipt>.post(
  '/expenses/:expenseId/receipt',
  name: 'AttachReceipt',
  incoming: IncomingAttachReceipt.contract,
  authentication: .required,
  idempotency: Idempotency.notApplicable(reason: 'a second claim of the upload gives 409'),
  description: 'Attach a ready upload to an expense as its receipt.',
  responses: {200: ResponseSpec.of(Expense.contract)},
  issues: {
    NotFound.info,
    UploadNotFound.info,
    UploadNotReady.info,
    UploadAlreadyClaimed.info,
    UploadPurposeMismatch.info,
  },
);

/// Gives an expense of the caller. An expense of an other user is `404`, so a caller cannot know that it exists.
final class GetExpenseHandler extends ActionHandler<IncomingExpenseId> {
  /// Makes the handler.
  const GetExpenseHandler(this.deps);

  /// The dependencies of the request.
  final ReceiptsDeps deps;

  @override
  Future<Reply> handle(IncomingExpenseId incoming, RequestContext ctx) async =>
      switch (_own(deps, incoming.expenseId, ctx)) {
        final expense? => Reply.ok(Expense.contract.of(expense)),
        null => Reply.fail(NotFound('expense', id: incoming.expenseId)),
      };
}

// #docregion claim
/// Claims the upload as the receipt of the expense. The claim checks the owner, the state and the purpose.
final class AttachReceiptHandler extends ActionHandler<IncomingAttachReceipt> {
  /// Makes the handler.
  const AttachReceiptHandler(this.deps);

  /// The dependencies of the request.
  final ReceiptsDeps deps;

  @override
  Future<Reply> handle(IncomingAttachReceipt incoming, RequestContext ctx) async {
    final (expense, subject) = (_own(deps, incoming.expenseId, ctx), ctx.identity?.subject);
    if (expense == null || subject == null) return Reply.fail(NotFound('expense', id: incoming.expenseId));
    final claimed = await receiptUploads.claim(
      UploadId(incoming.uploadId),
      deps,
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
// #enddocregion claim

Expense? _own(ReceiptsDeps deps, String id, RequestContext ctx) => switch (deps.expenses[id]) {
  final expense? when expense.owner == ctx.identity?.subject => expense,
  _ => null,
};
