# Permissions, also for each field

Decide what an authenticated caller can do: check the permissions of the app in the gates of a handler, refuse
one field of a request, hide a resource of another team, and show a field only to some callers. This page
describes cadence 0.1, a pre-release.

## When to use it

[Authentication](authentication.md) says who the caller is, and the engine checks the scopes of the token.
Permissions are the rules of your app: roles, teams, tenants, limits. cadence has no role or policy engine. It gives the gates, the issue kinds and the place to
document the rules; the app writes the rules.

| Check | Where | Response |
|---|---|---|
| Scopes, kinds of credential, the age of the sign-in | `Endpoint.access`, by the engine | 401 or 403 |
| A permission for the request | `ensureAuthorized` | 403 |
| A permission for one field of the request | `ensureAuthorized`, with the path of the field | 403 at the field |
| A paid feature | `ensurePaid` | 402 |
| A permission for one resource | `ensureAuthorizedFor`, after `load` | 403, or 404 to hide the resource |
| A field of the response | The handler, when it makes the response | 200 without the field |

## Setup

Keep the permissions on the user of the app. `resolveUser` loads it one time for each request, with the identity,
so each gate reads it from memory:

<!-- sample: ../samples/lib/guides/permissions.dart#staff -->
```dart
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
```

Document the permissions and the feature on the endpoint. The engine does not check them, but the API
description shows them, and the `issues` list the statuses:

<!-- sample: ../samples/lib/guides/permissions.dart#refund-endpoint -->
```dart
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
```

Check them in the gates of the handler. Collect each problem with `Checked.every`, so a caller learns all of them
at once:

<!-- sample: ../samples/lib/guides/permissions.dart#refund-handler -->
```dart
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
```

The engine calls the gates after the request parsed, in a fixed order: `ensureAuthorized`, then `ensurePaid`, then
`handle`. A caller with no permission gets 403 and never
learns whether the company paid.

## A field of the request

Give the issue the path of the field: `at: IssuePath.body / 'amountCents'`. The source of the issue becomes `body`,
and the problem document points at `/body/amountCents`, so a form can show the error next to the field.

## One resource

A `ResourceHandler` has a third gate, `ensureAuthorizedFor`, which runs after `load` and gets the resource. Give
`NotFound` instead of `Forbidden` when the caller must not learn that the resource exists:

<!-- sample: ../samples/lib/guides/permissions.dart#employee-handler -->
```dart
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
```

A `NotFound` from `ensureAuthorized` or `ensureAuthorizedFor` gives 404; each other issue gives 403.

## A field of the response

There is no rule in the contract that hides a field. The handler makes the response for the caller: it leaves the
field out, as `salaryCents` above. Make the field optional in the contract of the response, and say in its
description which permission shows it.

## Options

| Member | Default | What it does |
|---|---|---|
| `Access.permissions` | None | The permissions of the app that the gates check. Documentation only |
| `Access.feature` | `null` | The paid feature that `ensurePaid` checks. Documentation only |
| `ensureAuthorized(incoming, ctx)` | Passes | The gate of the request. A `Fail` gives 403, or 404 for `NotFound` |
| `ensurePaid(incoming, ctx)` | Passes | The gate of the payment. A `Fail` gives 402 |
| `ensureAuthorizedFor(incoming, resource, ctx)` | Passes | The gate of one resource, in a `ResourceHandler` |
| `ctx.userAs<T>()` | — | The user of the app, as a `Checked<T>` |

## Issues and statuses

| Issue | Status | When |
|---|---|---|
| `cadence.forbidden` | 403 | A gate refused. `permission` names the permission, and the pointer can name a field |
| `cadence.payment_required` | 402 | `ensurePaid` refused. `feature` and `plan` say what to buy |
| `cadence.not_found` | 404 | A gate hid the resource |

List each kind on the endpoint, in `issues`, so the API description has it.

## Tests

`MkAuthenticator.as(user)` from `cadence_test` makes each caller that user, with no token:

<!-- sample: ../samples/test/permissions_test.dart#test -->
```dart
/// The app, with each caller as the [staff].
MkApp<Map<String, Employee>> appAs(Staff staff) => MkApp(
  routes: hrRoutes,
  dependencies: {'emp_1': const Employee('emp_1', 'Ana', team: 'sales', salaryCents: 600000)},
  authenticator: MkAuthenticator.as(staff),
  work: const UnitOfWork.none(reason: 'the employees are in memory'),
);

MkRequest refund(int amountCents) => MkRequest.post('/refunds', data: {'orderId': 'ord_1', 'amountCents': amountCents});

void main() {
  const clerk = Staff('stf_1', team: 'sales', permissions: {'refunds.create'}, plan: 'business');

  test('a clerk can make a small refund, and gets 403 at the field for a large one', () async {
    expect(await appAs(clerk).send(refund(2500)), hasStatus(200));
    final res = await appAs(clerk).send(refund(25000));
    expect(res, allOf(hasProblem(status: 403), hasIssue(code: 'cadence.forbidden', pointer: '/body/amountCents')));
  });

  test('authorization runs before payment: a caller with no permission never sees 402', () async {
    const free = Staff('stf_2', team: 'sales', permissions: {'refunds.create'});
    expect(await appAs(free).send(refund(2500)), hasProblem(status: 402));
    expect(await appAs(const Staff('stf_3', team: 'sales')).send(refund(2500)), hasProblem(status: 403));
  });

  test('a member of another team gets 404, and only salaries.read shows the salary', () async {
    expect(await appAs(clerk).send(MkRequest.get('/employees/emp_1')), hasData({'id': 'emp_1', 'name': 'Ana'}));
    const manager = Staff('stf_4', team: 'sales', permissions: {'salaries.read'});
    expect(await appAs(manager).send(MkRequest.get('/employees/emp_1')), hasData(containsPair('salaryCents', 600000)));
    const other = Staff('stf_5', team: 'support', permissions: {'salaries.read'});
    expect(await appAs(other).send(MkRequest.get('/employees/emp_1')), hasProblem(status: 404));
  });
}
```

## Limits

- The engine does not check `Access.permissions` or `Access.feature`. If a handler has no gate, the endpoint is
  open to each authenticated caller with the scopes.
- No rule hides a field of a response for you. The handler decides.
- The gates run before `handle`, but after the request parsed. A request that does not parse gets 400 or 422,
  also when the caller has no permission.

