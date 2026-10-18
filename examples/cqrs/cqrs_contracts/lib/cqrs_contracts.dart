/// The public contracts of the CQRS to-do service. Server code and client code can use them.
///
/// A contract tells how a request or a response looks on the wire, and how to read it into a Dart value. The
/// service and its clients use the same contracts, so the two sides agree. The contracts do no I/O.
///
/// The files:
///
/// | File | Contents |
/// |---|---|
/// | `tasks/task_commands.dart` | The write side: `CreateTask`, `UpdateTask` and `DeleteTask` |
/// | `tasks/task_queries.dart` | The read side: `GetTask` and `ListTasks`, and the public form of a task |
/// | `tasks/outgoing_change.dart` | The `202` body of each command: the id and the version of the task |
/// | `tasks/task_changed.dart` | The event `TaskChanged`. The projector reads it, and so can other services |
/// | `tasks/task_rules.dart` | The rules of the fields of a task, for example the length of a title |
///
/// The files that end in `.g.dart` come from `cadence_contract_gen`. Do not change them by hand.
///
/// Do not import `cqrs_service` here. A client must not see the code of the server.
library;

export 'tasks/outgoing_change.dart';
export 'tasks/task_changed.dart';
export 'tasks/task_commands.dart';
export 'tasks/task_queries.dart';
export 'tasks/task_rules.dart';
