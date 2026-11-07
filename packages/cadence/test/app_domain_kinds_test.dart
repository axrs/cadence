import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A kind that only a `ResponseSpec.problem` documents.
const _skuTaken = IssueInfo<DomainIssue>('shop.sku_taken', status: 409);

/// A kind that the issues of the endpoint document.
const _outOfStock = IssueInfo<DomainIssue>('shop.out_of_stock', status: 422);

Route<Object?, Object?> _route(String name, {Set<IssueInfo> issues = const {}, Map<int, ResponseSpec>? responses}) =>
    Route.handle(
      Endpoint<Object?>.get(
        '/${name.toLowerCase()}',
        name: name,
        incoming: RequestContract<Object?>(name: 'Incoming$name', read: (r) => r.build(() => null)),
        authentication: .none,
        issues: issues,
        responses: responses ?? const {204: ResponseSpec.empty()},
      ),
      (_, _, _) async => const Reply.noContent(),
    );

void main() {
  test('domainKinds has the kinds of the issues and of each problem response, and no kind of cadence', () {
    final app = expectPass(
      App.build<Object?, Object?>(
        routes: [
          _route('Stock', issues: {_outOfStock, NotFound.info}),
          _route(
            'Create',
            responses: {
              204: const ResponseSpec.empty(),
              409: const ResponseSpec.problem(issues: {_skuTaken}),
            },
          ),
        ],
        root: null,
        work: const UnitOfWork.none(reason: 'a test'),
      ),
    );
    expect(app.domainKinds, {'shop.out_of_stock': 422, 'shop.sku_taken': 409});
  });
}
