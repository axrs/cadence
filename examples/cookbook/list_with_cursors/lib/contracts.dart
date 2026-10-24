/// The contracts of the recipe: a task, the filters of the list, and the endpoint `ListTasks`.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The state of a task.
enum TaskStatus {
  /// The task is not done.
  open,

  /// The task is done.
  done,
}

/// A task in a response.
final class Task {
  /// Makes the task.
  const Task({required this.id, required this.title, required this.status, required this.priority});

  /// The public id, for example `tsk_1`.
  final String id;

  /// The title.
  final String title;

  /// The state.
  final TaskStatus status;

  /// The priority, from 1 (high) to 5 (low).
  final int priority;

  /// The contract of a task.
  static const contract = Contract<Task>(name: 'Task', schema: ObjectRule(_read), toData: _toData);

  static Checked<Task> _read(ObjectReader f) {
    final id = f.required('id', const Described(TextRule(), 'The public id of the task.'));
    final title = f.required('title', const Described(TextRule(), 'The title of the task.'));
    final status = f.required('status', const Described(Choice(TaskStatus.values), 'The state of the task.'));
    final priority = f.required('priority', const Described(Integer(min: 1, max: 5), 'The priority, 1 is high.'));
    return f.build(() => Task(id: id(), title: title(), status: status(), priority: priority()));
  }

  static Object? _toData(Task task) => {
    'id': task.id,
    'title': task.title,
    'status': task.status.name,
    'priority': task.priority,
  };
}

// #docregion filters
/// The sorts of the list. A client gives `?sort=priority` or `?sort=-title`.
enum TaskSort {
  /// By title, from A to Z.
  title,

  /// By priority, from high to low.
  priority,
}

/// The filters of the list. Each field names its operators. An other operator gets `422`.
final class TaskFilter {
  /// Makes the filters. A filter that is `null` keeps each task.
  const TaskFilter({this.status, this.priority, this.title});

  /// `filter[status]=open` or `filter[status][in]=open,done`.
  final Filter<TaskStatus>? status;

  /// `filter[priority][lte]=2`.
  final Filter<int>? priority;

  /// `filter[title][prefix]=Buy`.
  final Filter<String>? title;

  /// The filter set of the list.
  static const set = FilterSet<TaskFilter>('TaskFilter', _read);

  static Checked<TaskFilter> _read(FilterReader f) {
    final status = f.field('status', const Choice(TaskStatus.values), ops: const {FilterOp.eq, FilterOp.in_});
    final priority = f.field('priority', const Integer(min: 1, max: 5), ops: const {FilterOp.gte, FilterOp.lte});
    final title = f.field('title', const TextRule(minLength: 1, maxLength: 64), ops: const {FilterOp.prefix});
    return f.build(() => TaskFilter(status: status(), priority: priority(), title: title()));
  }
}
// #enddocregion filters

// #docregion request
/// A request for one page of tasks.
final class IncomingListTasks {
  /// Makes the request.
  const IncomingListTasks(this.page, this.filter);

  /// The limit, the sort and the cursor.
  final PageRequest<TaskSort> page;

  /// The filters.
  final TaskFilter filter;

  /// The paging rules: cursors, by priority by default, 20 tasks for each page, 100 at most.
  static const paging = Paging<TaskSort>.cursor(
    sorts: TaskSort.values,
    defaultSort: 'priority',
    tieBreaker: 'id',
    limit: 20,
    maxLimit: 100,
  );

  /// The contract of the request.
  static const contract = RequestContract<IncomingListTasks>(name: 'IncomingListTasks', read: _read);

  static Checked<IncomingListTasks> _read(RequestReader r) {
    final page = r.page(paging);
    final filter = r.filters(TaskFilter.set);
    return r.build(() => IncomingListTasks(page(), filter()));
  }
}

/// `GET /tasks`: one page of tasks, with filters and a sort.
final listTasks = Endpoint<IncomingListTasks>.get(
  '/tasks',
  name: 'ListTasks',
  incoming: IncomingListTasks.contract,
  authentication: Authentication.none,
  description: 'List the tasks, one page at a time.',
  responses: {200: ResponseSpec.page(Task.contract)},
);
// #enddocregion request
