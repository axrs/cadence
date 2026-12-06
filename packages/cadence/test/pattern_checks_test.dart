import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

const _open = TextRule(pattern: r'^[a-z]+$', patternName: 'word');
const _bounded = TextRule(maxLength: 20, pattern: r'^[a-z]+$', patternName: 'word');
const _plain = TextRule();

Checked<String> _readOrder(ObjectReader f) {
  final sku = f.required('sku', _open);
  final note = f.required('note', _bounded);
  final tags = f.required('tags', const Many(_open));
  final labels = f.required('labels', const MapOf(_plain, key: _open));
  final card = f.required('card', const ObjectRule(_readCard));
  final payment = f.required('payment', const Union('type', {'card': ObjectRule(_readCard)}));
  return f.build(() => '${sku.value}${note.value}${tags.value}${labels.value}${card.value}${payment.value}');
}

Checked<String> _readCard(ObjectReader f) {
  final number = f.required('number', _open);
  return f.build(() => number.value);
}

Checked<String> _readRequest(RequestReader r) {
  final id = r.path('id', _open);
  final q = r.query('q', _bounded);
  final tag = r.header('x-tag', _plain);
  final session = r.cookie('session', _open);
  final order = r.body(const ObjectRule(_readOrder));
  return r.build(() => '${id.value}${q.value}${tag.value}${session.value}${order.value}');
}

Checked<String> _readBounded(RequestReader r) {
  final id = r.path('id', _bounded);
  final tag = r.header('x-tag', _plain);
  return r.build(() => '${id.value}${tag.value}');
}

const _outgoing = Contract<String>(name: 'OutgoingWord', schema: _open, toData: _toData);

Object? _toData(String value) => value;

Route<Object?, String> _route(String name, RequestContract<String> incoming) => Route.of(
  Endpoint<String>(
    name: name,
    method: .put,
    path: '/${name.toLowerCase()}/:id',
    incoming: incoming,
    authentication: .none,
    responses: const {200: ResponseSpec.of(_outgoing)},
  ),
  (deps) => FakeHandler(deps),
);

Checked<App<String, String>> _build(List<Route<Object?, String>> routes) => App.build<String, String>(
  routes: routes,
  root: 'root',
  work: const UnitOfWork.none(reason: 'test'),
);

List<Issue> _patternWarnings(App<String, String> app) => [
  for (final warning in app.warnings)
    if (warning.params['rule'] == 'pattern_without_max_length') warning,
];

/// The fields of the request that have a pattern with no `maxLength`.
const patternFields = [
  ['path', 'id'],
  ['cookies', 'session'],
  ['body', 'sku'],
  ['body', 'tags', 'item'],
  ['body', 'labels', 'key'],
  ['body', 'card', 'number'],
  ['body', 'payment', 'card', 'number'],
];

void main() {
  group('a request with a pattern with no maxLength in each part', () {
    final warnings = _patternWarnings(
      _build([
        _route('CreateOrder', const RequestContract(name: 'IncomingOrder', read: _readRequest, body: .required)),
      ]).valueOrNull!,
    );

    test('App.build builds the app, and warns for each field', () {
      expect(warnings.map((warning) => warning.params['fields']), patternFields);
    });

    test('each warning is a warning of the route', () {
      expect(warnings.map((warning) => warning.severity), everyElement(Severity.warning));
      expect(warnings.map((warning) => warning.pointer), everyElement('/routes/CreateOrder'));
    });

    test('a warning names the route, the field, the contract and maxLength', () {
      expect(
        '${warnings.first.hint}',
        allOf(contains('CreateOrder'), contains('/path/id'), contains('IncomingOrder'), contains('maxLength')),
      );
    });
  });

  test('App.build gives no warning for a pattern with a maxLength, a rule with no pattern, or a response', () {
    final app = _build([_route('GetOrder', const RequestContract(name: 'IncomingId', read: _readBounded))]);
    expect(app.valueOrNull!.warnings, isEmpty);
  });

  test('each endpoint gets its own warnings', () {
    final app = _build([
      _route('CreateOrder', const RequestContract(name: 'IncomingOrder', read: _readRequest, body: .required)),
      _route('GetOrder', const RequestContract(name: 'IncomingId', read: _readBounded)),
      _route('CopyOrder', const RequestContract(name: 'IncomingOrder', read: _readRequest, body: .required)),
    ]).valueOrNull!;
    expect(_patternWarnings(app).map((warning) => warning.pointer).toSet(), {
      '/routes/CreateOrder',
      '/routes/CopyOrder',
    });
  });
}
