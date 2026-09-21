/// A unit of work in memory, which records each step and checks the scope of each work.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The issue of a store call outside the open work of its request.
///
/// `MkQueue.reply` gives it if the zone of the call holds a work that is not open. For example, the code did not
/// await a store call, and the call ran after the settle step. The code is `cadence_test.store_called_outside_work`,
/// and the status is 500.
final class StoreCalledOutsideWork extends DomainIssue {
  /// Makes the kind for the [call] of the [store], in the work [workId].
  const StoreCalledOutsideWork({required this.store, required this.call, required this.workId});

  /// The public description of this kind.
  static const info = IssueInfo<StoreCalledOutsideWork>('cadence_test.store_called_outside_work', status: 500);

  /// The name of the store.
  final String store;

  /// The call, as text. It names the method.
  final String call;

  /// The id of the work, which is the id of its request.
  final String workId;

  @override
  IssueInfo<StoreCalledOutsideWork> get descriptor => info;

  @override
  Map<String, Object?> get params => {'store': store, 'call': call, 'workId': workId};

  @override
  String toString() => 'StoreCalledOutsideWork($store, $call, $workId)';
}

/// The issue of a work that did not commit or roll back.
///
/// The code is `cadence_test.work_not_settled`, and the status is 500.
final class WorkNotSettled extends DomainIssue {
  /// Makes the kind for the work [workId] in the [state].
  const WorkNotSettled(this.workId, this.state);

  /// The public description of this kind.
  static const info = IssueInfo<WorkNotSettled>('cadence_test.work_not_settled', status: 500);

  /// The id of the work.
  final String workId;

  /// The state of the work.
  final WorkState state;

  @override
  IssueInfo<WorkNotSettled> get descriptor => info;

  @override
  Map<String, Object?> get params => {'workId': workId, 'state': state.name};
}

/// A [UnitOfWork] in memory. The request dependencies are the root dependencies.
///
/// The [log] records each step, with the number of the work: `begin#1`, `commit#1`, `rollback#2`. Give the
/// unit of work to `MkApp(work:)`, and read the log in the test.
///
/// ```dart
/// final work = FakeUnitOfWork<ShopDeps>();
/// final app = MkApp(routes: routes, dependencies: deps, work: work);
/// await app.send(MkRequest.get('/products/prd_1'));
/// expect(work.log, ['begin#1', 'commit#1']);
/// expect(work.verify(), isPass());
/// ```
///
/// An `MkQueue` refuses a call in the zone of a work that is not open. [verify] lists each refused call, and each
/// work that did not commit or roll back.
final class FakeUnitOfWork<D> implements UnitOfWork<D, D> {
  /// Makes the unit of work. The default [retry] has 3 attempts and does not wait between them.
  FakeUnitOfWork({this.retry = const RetryPolicy(backoff: Backoff.none())});

  @override
  final RetryPolicy retry;

  /// The steps of all works, in order.
  final List<String> log = [];

  /// The works, in the order of `begin`.
  final List<FakeWork<D>> works = [];

  /// The store calls that came after the work of their request closed.
  final List<StoreCalledOutsideWork> outside = [];

  IssueKind? _failBegin;
  IssueKind? _failCommit;
  var _retryableCommits = 0;

  @override
  D Function(D root) get unbound =>
      (root) => root;

  /// Makes the next `begin` fail with [kind]. The engine then gives a `503`.
  void failNextBegin([IssueKind kind = const Unavailable()]) => _failBegin = kind;

  /// Makes the next `commit` fail with [kind]. The engine then gives a `500`.
  void failNextCommit([IssueKind kind = const Unavailable()]) => _failCommit = kind;

  /// Makes the next [count] commits fail as a concurrent update, as a serialization failure of a database.
  ///
  /// The commit gives `Conflict(reason: 'concurrent_update')`, so the engine runs the request again. If the
  /// attempts of [retry] run out, the response is `409`.
  void failNextCommitAsRetryable([int count = 1]) => _retryableCommits = count;

  @override
  Future<Checked<Work<D>>> begin(D root, {required String requestId, WorkOptions options = const WorkOptions()}) async {
    if (_failBegin case final kind?) {
      _failBegin = null;
      log.add('begin failed');
      return Fail(Issues.single(kind));
    }
    final work = FakeWork<D>._(this, works.length + 1, requestId, root, options);
    works.add(work);
    log.add('begin#${work.number}');
    return Pass(work);
  }

  /// Checks the scope of each work.
  ///
  /// The result is a `Fail` with each [StoreCalledOutsideWork], and a [WorkNotSettled] for each work that did not
  /// commit or roll back. This method does not throw.
  Checked<void> verify() {
    final issues = [
      for (final kind in outside) Issue(kind),
      for (final work in works)
        if (work.state != WorkState.closed) Issue(WorkNotSettled(work.id, work.state)),
    ];
    return issues.isEmpty ? Checked.ok : Fail(Issues.of(issues.first, issues.skip(1)));
  }

  @override
  String toString() => 'FakeUnitOfWork(${works.length} works)';
}

/// One work of a [FakeUnitOfWork].
final class FakeWork<D> implements Work<D> {
  FakeWork._(this._unit, this.number, this.id, this.dependencies, this.options);

  final FakeUnitOfWork<D> _unit;

  /// The number of the work in its unit of work, from 1.
  final int number;

  @override
  final String id;

  @override
  final D dependencies;

  /// The options that the engine gave to `begin`, for example `readOnly: true` for a `GET`.
  final WorkOptions options;

  @override
  WorkState state = WorkState.open;

  @override
  Checked<void> check() => Work.checkFor(this);

  @override
  Future<Checked<void>> commit() async {
    var failure = _unit._failCommit;
    _unit._failCommit = null;
    if (failure == null && _unit._retryableCommits > 0) {
      _unit._retryableCommits--;
      failure = const Conflict(reason: 'concurrent_update');
    }
    return _close(failure == null ? 'commit#$number' : 'commit#$number failed') ??
        (failure == null ? Checked.ok : Fail(Issues.single(failure)));
  }

  @override
  Future<Checked<void>> rollback() async => _close('rollback#$number') ?? Checked.ok;

  /// Records a store call that came after this work closed.
  void recordOutside(StoreCalledOutsideWork issue) => _unit.outside.add(issue);

  /// Closes the work, and logs the [step]. If the work is not open, gives a `Fail` with `WorkClosed`.
  Fail<void>? _close(String step) {
    if (state != WorkState.open) {
      _unit.log.add('$step refused');
      return Fail(Issues.single(const WorkClosed()));
    }
    state = WorkState.closed;
    _unit.log.add(step);
    return null;
  }

  @override
  String toString() => 'FakeWork($number, $id, ${state.name})';
}
