import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/slow_handler.dart' show readMode;

/// The actions that ran, in the order that they ran.
final undone = <String>[];

/// The route `POST /change/:mode`. It adds two actions, then fails if the mode is `fail`.
final change = Route<String, String>.of(
  const Endpoint<String>.post(
    '/change/:mode',
    name: 'Change',
    incoming: RequestContract<String>(name: 'IncomingChange', read: readMode),
    authentication: .none,
    idempotency: Idempotency.notApplicable(reason: 'a test route'),
    responses: {
      204: ResponseSpec.empty(),
      409: ResponseSpec.problem(issues: {Conflict.info}),
    },
  ),
  (_) => const _Change(),
);

final class _Change extends ActionHandler<String> {
  const _Change();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    for (final name in ['first', 'second']) {
      Work.onRollback(() async {
        undone.add(name);
        return name == 'first' && incoming == 'bad' ? Fail(Issues.single(const Unavailable())) : Checked.ok;
      });
    }
    return incoming == 'pass' ? const Reply.noContent() : Reply.fail(const Conflict());
  }
}

void main() {
  late FakeUnitOfWork<String> work;
  late MkApp<String> app;
  setUp(() {
    undone.clear();
    work = FakeUnitOfWork<String>();
    app = MkApp<String>(routes: [change], deps: 'deps', work: work);
  });

  test('outside the zone of a work, onRollback keeps nothing', () {
    expect(Work.onRollback(() async => Checked.ok), isFalse);
  });

  test('a work that commits runs no action', () async {
    expect(await app.send(MkRequest.post('/change/pass')), hasStatus(204));
    expect(undone, isEmpty);
  });

  test('a work that rolls back runs each action one time, the last action first', () async {
    expect(await app.send(MkRequest.post('/change/fail')), hasStatus(409));
    expect(undone, ['second', 'first']);
  });

  test('a commit that fails runs the actions', () async {
    work.failNextCommit();
    expect(await app.send(MkRequest.post('/change/pass')), hasStatus(500));
    expect(undone, ['second', 'first']);
  });

  test('a failed action goes to the log, and the other actions still run', () async {
    expect(await app.send(MkRequest.post('/change/bad')), hasStatus(409));
    expect(undone, ['second', 'first']);
    expect(app.logs.where((entry) => entry.message.startsWith('An action after the rollback failed')), hasLength(1));
  });
}
