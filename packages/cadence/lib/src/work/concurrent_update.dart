/// The check for a work that failed because of a concurrent update.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'unit_of_work.dart';

/// Whether [issues] has a `Conflict` that a concurrent update caused.
bool isConcurrentUpdate(Issues? issues) =>
    issues?.any(
      (issue) => switch (issue.kind) {
        Conflict(:final reason) => reason == UnitOfWork.concurrentUpdate.reason,
        // An issue has many kinds, and an app adds its own. The other kinds share one answer.
        // ignore: avoid-wildcard-cases-with-sealed-classes
        _ => false,
      },
    ) ??
    false;
