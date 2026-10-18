/// The dependencies of the to-do service.
///
/// The engine makes one `TodoDeps` for each unit of work, with `todoWork` in `build_todo_app.dart`. Thus each
/// store of a request reads and writes the transaction of that request. A handler gets only the stores that it
/// needs, from the static function `_create` of its route.
library;

import 'package:cadence/cadence.dart';

import 'read/task_views.dart';
import 'tasks/task_store.dart';
import 'todo_database.dart';
import 'todo_outbox_store.dart';

/// The dependencies that the routes and the effect handlers get for each unit of work.
final class TodoDeps {
  /// Makes the dependencies.
  const TodoDeps({required this.tasks, required this.views, required this.outbox});

  /// Makes the dependencies on the [tables]: a transaction, or the committed rows of a database.
  factory TodoDeps.on(TodoTables tables, {required DateTime Function() now}) => TodoDeps(
    tasks: TaskStore(tables),
    views: TaskViewStore(tables),
    outbox: TodoOutboxStore(tables, now: now),
  );

  /// The write model. Only the command handlers use it.
  final TaskStore tasks;

  /// The read model. Only the projector writes it, and only the query handlers read it.
  final TaskViewStore views;

  /// The outbox. The engine adds the events to it, and the relay delivers them. The handlers do not use it.
  final OutboxStore outbox;
}
