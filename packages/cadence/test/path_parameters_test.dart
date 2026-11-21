import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

Checked<String> _readShop(RequestReader r) {
  final shop = r.path('shopId', const TextRule());
  return r.build(() => shop.value);
}

const _readsId = RequestContract<String>(name: 'IncomingId', read: _readId);
const _readsShop = RequestContract<String>(name: 'IncomingShop', read: _readShop);

Route<Object?, String> _route(String name, String path, RequestContract<String> incoming) => Route.of(
  Endpoint<String>.get(
    path,
    name: name,
    incoming: incoming,
    authentication: .none,
    responses: const {204: ResponseSpec.empty()},
  ),
  (deps) => FakeHandler(deps),
);

void main() {
  test('App.build refuses a path parameter that the contract reads and the template does not have', () {
    final built = App.build<String, String>(
      routes: [
        _route('GetNote', '/notes/:noteId', _readsId),
        _route('GetCard', '/cards/:cardId', _readsId),
      ],
      root: 'root',
      work: const UnitOfWork.none(reason: 'test'),
    );
    final issues = [
      for (final issue in built.issuesOrNull!)
        if (issue.params['rule'] == 'path_parameter_not_in_template') issue,
    ];
    expect(issues, hasLength(2), reason: 'each route gives its issue');
    expect(
      issues.first.hint.toString(),
      allOf(contains('GetNote'), contains('id'), contains('/notes/:noteId'), contains('noteId')),
    );
  });

  test('App.build warns for a parameter of the template that the contract does not read, and builds', () {
    final built = App.build<String, String>(
      routes: [_route('GetNote', '/shops/:shopId/notes/:noteId', _readsShop)],
      root: 'root',
      work: const UnitOfWork.none(reason: 'test'),
    );
    final warnings = built.valueOrNull!.warnings;
    expect(warnings.single.params, containsPair('rule', 'path_parameter_not_read'));
  });

  test('App.build accepts a template and a contract with the same names', () {
    final built = App.build<String, String>(
      routes: [_route('GetNote', '/notes/:id', _readsId)],
      root: 'root',
      work: const UnitOfWork.none(reason: 'test'),
    );
    expect(built.valueOrNull?.warnings, isEmpty);
  });
}
