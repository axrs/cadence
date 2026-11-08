import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// A transaction in memory. It records each step in the log of its database.
final class MemoryTx {
  MemoryTx(this.number, this.log);
  final int number;
  final List<String> log;
}

/// The root of the process: a database in memory, with a log of the transactions.
final class Root {
  final log = <String>[];
  var count = 0;
  bool down = false;
  bool failCommit = false;
}

/// The request dependencies: one store on the transaction of the request.
final class Deps {
  Deps(this.tx);
  final MemoryTx? tx;
}

UnitOfWork<Root, Deps> memoryWork({bool withUnbound = true}) => TransactionUnitOfWork<Root, Deps, MemoryTx>(
  begin: (root, _) async {
    if (root.down) return Fail(Issues.single(const Unavailable()));
    final tx = MemoryTx(++root.count, root.log);
    root.log.add('begin#${tx.number}');
    return Pass(tx);
  },
  bind: (root, tx, work) => Deps(tx),
  commit: (tx) async {
    tx.log.add('commit#${tx.number}');
    return Checked.ok;
  },
  rollback: (tx) async {
    tx.log.add('rollback#${tx.number}');
    return Checked.ok;
  },
  unbound: withUnbound ? (root) => Deps(null) : null,
);

void main() {
  late Root root;
  setUp(() => root = Root());

  test('begin gives an open work with the request dependencies bound to its transaction', () async {
    final work = (await memoryWork().begin(root, requestId: 'req_1')).valueOrNull!;
    expect((work.id, work.state, work.dependencies.tx?.number), ('req_1', WorkState.open, 1));
    expect(root.log, ['begin#1']);
  });

  test('a bind that throws rolls back the transaction, and begin gives a Fail', () async {
    final unit = TransactionUnitOfWork<Root, Deps, MemoryTx>(
      begin: (root, _) async {
        final tx = MemoryTx(++root.count, root.log);
        root.log.add('begin#${tx.number}');
        return Pass(tx);
      },
      bind: (root, tx, work) => throw StateError('bind failed'),
      commit: (tx) async => Checked.ok,
      rollback: (tx) async {
        tx.log.add('rollback#${tx.number}');
        return Checked.ok;
      },
    );
    for (var i = 0; i < 3; i++) {
      final begun = await unit.begin(root, requestId: 'req_$i');
      expect(begun.issuesOrNull!.single.kind, isA<Unexpected>());
    }
    expect(root.log, ['begin#1', 'rollback#1', 'begin#2', 'rollback#2', 'begin#3', 'rollback#3']);
  });

  test('each request gets its own work and its own transaction', () async {
    final unit = memoryWork();
    final first = (await unit.begin(root, requestId: 'req_1')).valueOrNull!;
    final second = (await unit.begin(root, requestId: 'req_2')).valueOrNull!;
    expect(identical(first.dependencies.tx, second.dependencies.tx), isFalse);
    expect(await second.commit(), isA<Pass<void>>());
    expect(await first.rollback(), isA<Pass<void>>());
    expect(root.log, ['begin#1', 'begin#2', 'commit#2', 'rollback#1']);
  });

  test('commit and rollback close the work', () async {
    final unit = memoryWork();
    final committed = (await unit.begin(root, requestId: 'req_1')).valueOrNull!;
    await committed.commit();
    final rolledBack = (await unit.begin(root, requestId: 'req_2')).valueOrNull!;
    await rolledBack.rollback();
    expect((committed.state, rolledBack.state), (WorkState.closed, WorkState.closed));
  });

  test('the work is settling while the commit runs', () async {
    // The closure reads the variable, so it must be `late`.
    // ignore: avoid-unnecessary-local-late
    late Work<Deps> work;
    WorkState? during;
    final unit = TransactionUnitOfWork<Root, Deps, MemoryTx>(
      begin: (root, _) async => Pass(MemoryTx(1, root.log)),
      bind: (root, tx, work) => Deps(tx),
      commit: (tx) async {
        during = work.state;
        return Checked.ok;
      },
      rollback: (tx) async => Checked.ok,
    );
    work = (await unit.begin(root, requestId: 'req_1')).valueOrNull!;
    await work.commit();
    expect(during, WorkState.settling);
  });

  test('a closed work refuses a second commit or rollback with WorkClosed', () async {
    final work = (await memoryWork().begin(root, requestId: 'req_1')).valueOrNull!;
    await work.commit();
    for (final again in [work.commit, work.rollback]) {
      expect((await again()).issuesOrNull!.single.kind, isA<WorkClosed>());
    }
    expect(root.log, ['begin#1', 'commit#1']);
  });

  test('a failed begin gives its issues', () async {
    root.down = true;
    final result = await memoryWork().begin(root, requestId: 'req_1');
    expect(result.issuesOrNull!.single.kind, isA<Unavailable>());
  });

  test('a failed commit gives its issues, and the work closes', () async {
    final unit = TransactionUnitOfWork<Root, Deps, MemoryTx>(
      begin: (root, _) async => Pass(MemoryTx(1, root.log)),
      bind: (root, tx, work) => Deps(tx),
      commit: (tx) async => Fail(Issues.single(const Unavailable())),
      rollback: (tx) async => Checked.ok,
    );
    final work = (await unit.begin(root, requestId: 'req_1')).valueOrNull!;
    expect((await work.commit()).issuesOrNull!.single.kind, isA<Unavailable>());
    expect(work.state, WorkState.closed);
  });

  test('a commit that throws closes the work, and the error goes to the caller', () async {
    final unit = TransactionUnitOfWork<Root, Deps, MemoryTx>(
      begin: (root, _) async => Pass(MemoryTx(1, root.log)),
      bind: (root, tx, work) => Deps(tx),
      commit: (tx) => Future.error(StateError('connection lost')),
      rollback: (tx) async => Checked.ok,
    );
    final work = (await unit.begin(root, requestId: 'req_1')).valueOrNull!;
    await expectLater(work.commit(), throwsStateError);
    expect(work.state, WorkState.closed);
  });

  test('unbound makes request dependencies with no transaction, if the app gives the function', () {
    expect(memoryWork().unbound!(root).tx, isNull);
    expect(memoryWork(withUnbound: false).unbound, isNull);
  });
}
