import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// The policy of the tests: a parse keeps 5 issues.
const _policy = ContractPolicy(maxIssues: 5);

/// The rule of a chain of [depth] lists around a list of integers.
Schema<Object?> _chainRule(int depth) {
  Schema<Object?> chain = const Many(Integer());
  for (var level = 0; level < depth; level++) {
    chain = Many<Object?>(chain);
  }
  return chain;
}

/// Makes [depth] lists of one item around a list of [wrong] texts.
Object? _chain(int depth, int wrong) {
  Object? value = List.filled(wrong, 'x');
  for (var level = 0; level < depth; level++) {
    value = [value];
  }
  return value;
}

/// An object of four keys. Each key has a chain of four lists around three wrong values.
final _deep = ObjectRule<int>((f) {
  final fields = [for (var key = 0; key < 4; key++) f.required('k$key', _chainRule(4))];
  final late = f.optional('late', const Integer());
  f.check(() => Fail(Issues.single(const Required(), at: const IssuePath([FieldKey('rule')]))), fields: ['late']);
  return f.build(() => fields.length + (late.value ?? 0));
});

final _deepBody = {for (var key = 0; key < 4; key++) 'k$key': _chain(4, 3), 'extra': 1};

Checked<int> _readDeep(RequestReader r) {
  final body = r.body(_deep);
  final count = r.query('count', const Integer());
  return r.build(() => body.value + (count.value ?? 0));
}

const _contract = RequestContract<int>(name: 'Deep', read: _readDeep, body: .required);

List<(String?, String)> _found(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull!) (issue.pointer, issue.code),
];

void main() {
  group('a capped deep body', () {
    test('an object keeps the first issues in their order, and one TooManyIssues at the end', () {
      final result = _deep.parse(_deepBody, context: ParseContext.forSource(.body, policy: _policy));
      expect(_found(result), [
        ('/body/k0/0/0/0/0/0', 'cadence.type_mismatch'),
        ('/body/k0/0/0/0/0/1', 'cadence.type_mismatch'),
        ('/body/k0/0/0/0/0/2', 'cadence.type_mismatch'),
        ('/body/k1/0/0/0/0/0', 'cadence.type_mismatch'),
        ('/body/k1/0/0/0/0/1', 'cadence.type_mismatch'),
        ('/body', 'cadence.too_many_issues'),
      ]);
      expect(result.issuesOrNull!.last.params, {'limit': 5});
    });

    test('the request reader keeps the same issues, under the source body', () {
      final result = _contract.parse(
        RequestParts(
          body: DecodedBody(_deepBody),
          query: const {
            'count': ['x'],
          },
        ),
        policy: _policy,
      );
      expect(_found(result), [
        ('/body/k0/0/0/0/0/0', 'cadence.type_mismatch'),
        ('/body/k0/0/0/0/0/1', 'cadence.type_mismatch'),
        ('/body/k0/0/0/0/0/2', 'cadence.type_mismatch'),
        ('/body/k1/0/0/0/0/0', 'cadence.type_mismatch'),
        ('/body/k1/0/0/0/0/1', 'cadence.type_mismatch'),
        ('/body', 'cadence.too_many_issues'),
      ]);
      expect(result.issuesOrNull!.map((issue) => issue.at.segments.length), [6, 6, 6, 6, 6, 0]);
    });

    test('a deep chain at the cap gives each issue the full path', () {
      final rule = ObjectRule<Object?>((f) {
        final value = f.required('k', _chainRule(30));
        return f.build(() => value.value);
      });
      final result = rule.parse({'k': _chain(30, 7)}, context: ParseContext.forSource(.body, policy: _policy));
      final zeros = List.filled(30, '/0').join();
      expect(_found(result), [
        for (var index = 0; index < 5; index++) ('/body/k$zeros/$index', 'cadence.type_mismatch'),
        ('/body', 'cadence.too_many_issues'),
      ]);
    });

    test('exactly maxIssues issues keep each issue, with no TooManyIssues', () {
      final rule = ObjectRule<int>((f) {
        final first = f.required('a', _chainRule(2));
        final second = f.required('b', _chainRule(2));
        return f.build(() => first.value.hashCode + second.value.hashCode);
      });
      final result = rule.parse({'a': _chain(2, 5), 'b': _chain(2, 0)}, context: const ParseContext(policy: _policy));
      expect(_found(result), [for (var index = 0; index < 5; index++) ('/body/a/0/0/$index', 'cadence.type_mismatch')]);
    });
  });
}
