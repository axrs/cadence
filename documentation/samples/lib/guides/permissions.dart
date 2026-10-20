/// The samples of the guide to permissions, also for each field.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

// #docregion staff
/// A member of the staff: the user of the app, from `resolveUser`.
final class Staff {
  /// Makes the member [id] of the [team], with the [permissions].
  const Staff(this.id, {required this.team, this.permissions = const {}, this.plan = 'free'});

  /// The id.
  final String id;

  /// The team. A member sees only the employees of the same team.
  final String team;

  /// The permissions of the app, for example `refunds.create`.
  final Set<String> permissions;

  /// The plan of the company, for example `business`.
  final String plan;

  /// Gives `Checked.ok` if the member has the [permission]. Else gives a `Fail` with `Forbidden` at [at].
  Checked<void> can(String permission, {IssuePath at = IssuePath.root}) =>
      permissions.contains(permission) ? Checked.ok : Fail(Issues.single(Forbidden(permission: permission), at: at));
}
// #enddocregion staff

/// A request for a refund.
final class IncomingRefund {
  /// Makes the request.
  const IncomingRefund(this.orderId, this.amountCents);

  /// The order.
  final String orderId;

  /// The amount, in cents.
  final int amountCents;

  /// The contract of the request.
  static const contract = RequestContract<IncomingRefund>(
    name: 'IncomingRefund',
    read: _read,
    body: BodyRule.required,
  );

  static Checked<IncomingRefund> _read(RequestReader r) {
    final body = r.body(const ObjectRule<IncomingRefund>(_body));
    return r.build(() => body());
  }

  static Checked<IncomingRefund> _body(ObjectReader f) {
    final orderId = f.required('orderId', const TextRule(minLength: 1));
    final amountCents = f.required('amountCents', const Integer(min: 1));
    return f.build(() => IncomingRefund(orderId(), amountCents()));
  }

  /// The contract of the response: the same fields.
  static const outgoing = Contract<IncomingRefund>(name: 'Refund', schema: ObjectRule(_body), toData: _toData);

  static Object? _toData(IncomingRefund refund) => {'orderId': refund.orderId, 'amountCents': refund.amountCents};
}

// #docregion refund-endpoint
/// `POST /refunds`: makes a refund. A refund over 100.00 needs a second permission.
const createRefund = Endpoint<IncomingRefund>.post(
  '/refunds',
  name: 'CreateRefund',
  incoming: IncomingRefund.contract,
  authentication: Authentication.required,
  access: Access(permissions: {'refunds.create', 'refunds.large'}, feature: 'refunds'),
  idempotency: Idempotency.notApplicable(reason: 'the sample keeps nothing'),
  responses: {200: ResponseSpec.of(IncomingRefund.outgoing)},
  issues: {Forbidden.info, PaymentRequired.info},
);
// #enddocregion refund-endpoint

// #docregion refund-handler
/// Makes a refund. The gates run before [handle], in this sequence: `ensureAuthorized`, then `ensurePaid`.
final class CreateRefundHandler extends ActionHandler<IncomingRefund> {
  /// Makes the handler.
  const CreateRefundHandler();

  /// The largest amount that `refunds.create` permits, in cents.
  static const largeCents = 10000;

  @override
  Checked<void> ensureAuthorized(IncomingRefund incoming, RequestContext ctx) => ctx.userAs<Staff>().andThen(
    (staff) => Checked.every([
      staff.can('refunds.create'),
      if (incoming.amountCents > largeCents) staff.can('refunds.large', at: IssuePath.body / 'amountCents'),
    ]),
  );

  @override
  Checked<void> ensurePaid(IncomingRefund incoming, RequestContext ctx) => ctx.userAs<Staff>().andThen(
    (staff) => staff.plan == 'business'
        ? Checked.ok
        : Fail(Issues.single(const PaymentRequired(feature: 'refunds', plan: 'business'))),
  );

  @override
  Future<Reply> handle(IncomingRefund incoming, RequestContext ctx) async =>
      Reply.ok(IncomingRefund.outgoing.of(incoming));
}
// #enddocregion refund-handler

/// An employee.
final class Employee {
  /// Makes the employee.
  const Employee(this.id, this.name, {required this.team, required this.salaryCents});

  /// The id.
  final String id;

  /// The name.
  final String name;

  /// The team.
  final String team;

  /// The salary, in cents.
  final int salaryCents;
}

/// An employee in a response. The salary is `null` if the caller cannot read it.
final class OutgoingEmployee {
  /// Makes the response.
  const OutgoingEmployee(this.id, this.name, this.salaryCents);

  /// The id.
  final String id;

  /// The name.
  final String name;

  /// The salary in cents, or `null`.
  final int? salaryCents;

  /// The contract of the response.
  static const contract = Contract<OutgoingEmployee>(name: 'Employee', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingEmployee> _read(ObjectReader f) {
    final id = f.required('id', const TextRule());
    final name = f.required('name', const TextRule());
    final salaryCents = f.optional('salaryCents', const Integer());
    return f.build(() => OutgoingEmployee(id(), name(), salaryCents()));
  }

  static Object? _toData(OutgoingEmployee e) => {'id': e.id, 'name': e.name, 'salaryCents': ?e.salaryCents};
}

/// `GET /employees/:employeeId`: gives an employee of the team of the caller.
const getEmployee = Endpoint<String>(
  name: 'GetEmployee',
  method: HttpMethod.get,
  path: '/employees/:employeeId',
  incoming: RequestContract<String>(name: 'IncomingGetEmployee', read: _readEmployeeId),
  authentication: Authentication.required,
  access: Access(permissions: {'salaries.read'}),
  responses: {200: ResponseSpec.of(OutgoingEmployee.contract)},
  issues: {NotFound.info},
);

Checked<String> _readEmployeeId(RequestReader r) {
  final id = r.path('employeeId', const TextRule());
  return r.build(() => id());
}

// #docregion employee-handler
/// Gives an employee. A member of another team gets `404`, and only `salaries.read` shows the salary.
final class GetEmployeeHandler extends ResourceHandler<String, Employee> {
  /// Makes the handler with the [employees].
  const GetEmployeeHandler(this.employees);

  /// The employees, by id.
  final Map<String, Employee> employees;

  @override
  Future<Lookup<Employee>> load(String incoming, RequestContext ctx) async => switch (employees[incoming]) {
    final employee? => Lookup.found(employee),
    null => Lookup.missing(NotFound('employee', incoming)),
  };

  /// Runs after `load`. The gate gives `NotFound`, not `Forbidden`, so a caller does not learn that the employee
  /// exists.
  @override
  Checked<void> ensureAuthorizedFor(String incoming, Employee resource, RequestContext ctx) =>
      ctx.userAs<Staff>().andThen(
        (staff) => staff.team == resource.team ? Checked.ok : Fail(Issues.single(NotFound('employee', incoming))),
      );

  @override
  Future<Reply> handleFound(String incoming, Employee resource, RequestContext ctx) async {
    final showSalary = ctx.userAs<Staff>().valueOrNull?.permissions.contains('salaries.read') ?? false;
    final outgoing = OutgoingEmployee(resource.id, resource.name, showSalary ? resource.salaryCents : null);
    return Reply.ok(OutgoingEmployee.contract.of(outgoing));
  }
}
// #enddocregion employee-handler

/// The routes of the samples. Each route gets the employees, by id.
const hrRoutes = <Route<Object?, Map<String, Employee>>>[
  Route<IncomingRefund, Map<String, Employee>>.of(createRefund, _refund),
  Route<String, Map<String, Employee>>.of(getEmployee, GetEmployeeHandler.new),
];

CreateRefundHandler _refund(Map<String, Employee> employees) => const CreateRefundHandler();
