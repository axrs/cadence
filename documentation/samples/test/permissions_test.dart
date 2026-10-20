import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/guides/permissions.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion test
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
// #enddocregion test
