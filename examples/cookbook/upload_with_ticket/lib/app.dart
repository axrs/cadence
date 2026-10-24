/// The app, the authenticator, the roots and the local server of the recipe.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cadence_uploads/cadence_uploads.dart';
import 'package:cadence_uploads/testing.dart' show MkUploadStore;

import 'receipts.dart';

/// Finds the user of a bearer token in a fixed table.
///
/// Warning: Do not use this authenticator in production. The tokens are fixed texts. Use it only on a local machine
/// and in tests.
final class LocalAuthenticator implements Authenticator<ReceiptsDeps> {
  /// Makes the authenticator.
  const LocalAuthenticator();

  /// The subject of each token.
  static const tokens = {'local-ana': 'usr_ana', 'local-ben': 'usr_ben'};

  @override
  Future<AuthOutcome> authenticate(RawRequest request, ReceiptsDeps dependencies) async {
    final header = request.header('authorization');
    if (header == null) return const Anonymous();
    final subject = header.startsWith('Bearer ') ? tokens[header.substring(7)] : null;
    if (subject == null) return Refused(Issues.single(const AuthenticationInvalid('the token is not known')));
    return Authenticated(Identity(subject: subject, issuer: 'receipts-local', kind: CredentialKind.user));
  }
}

// #docregion app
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
// #enddocregion app

/// Gives one expense of each local user.
Map<String, Expense> sampleExpenses() => {
  'exp_1': Expense(id: 'exp_1', owner: 'usr_ana', title: 'Train to Lyon'),
  'exp_2': Expense(id: 'exp_2', owner: 'usr_ben', title: 'Hotel'),
};

/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
ReceiptsDeps toolingRoot() => ReceiptsDeps(uploads: MkUploadStore(), expenses: sampleExpenses());

// #docregion local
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
// #enddocregion local
