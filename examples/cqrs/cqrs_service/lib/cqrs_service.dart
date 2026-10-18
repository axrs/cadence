/// The write model, the read model, the outbox and the handlers of the CQRS to-do service.
///
/// Only the server uses this library. The service keeps each change (a command) apart from each read (a query).
/// Each side has its own model of a task.
///
/// The flow of a command, for example `PUT /tasks/tsk_1`:
///
/// 1. The engine reads the request with the contract of `cqrs_contracts`, and calls the command handler.
/// 2. The handler changes the write model, and records the event `TaskChanged`.
/// 3. The engine adds the event to the outbox in the same transaction, and gives `202`.
/// 4. After the response, the engine delivers the event to the projector. The projector writes the read model.
/// 5. A query handler reads only the read model.
///
/// The files, in the sequence of that flow:
///
/// | File | Contents |
/// |---|---|
/// | `build_todo_app.dart` | `buildTodoApp`: the routes, the unit of work, the outbox and the effects together. Start here |
/// | `todo_deps.dart` | `TodoDeps`: the stores that a handler gets for each unit of work |
/// | `tasks/task_handlers.dart` | The command handlers of the write side |
/// | `tasks/task_store.dart` | The write model: `Task` and `TaskStore` |
/// | `todo_outbox_store.dart` | The outbox, which keeps each event until its delivery |
/// | `read/task_projector.dart` | The projector, which changes each event into a view |
/// | `read/task_views.dart` | The read model: `TaskView` and `TaskViewStore` |
/// | `read/query_handlers.dart` | The query handlers of the read side |
/// | `todo_database.dart` | A database in memory with transactions. All the stores use it |
///
/// `bin/server.dart` serves the app on a local machine, and `roots.dart` gives the roots of the `cadence` command.
library;

export 'build_todo_app.dart';
export 'read/query_handlers.dart';
export 'read/task_projector.dart';
export 'read/task_views.dart';
export 'tasks/task_handlers.dart';
export 'tasks/task_store.dart';
export 'todo_database.dart';
export 'todo_deps.dart';
export 'todo_outbox_store.dart';
