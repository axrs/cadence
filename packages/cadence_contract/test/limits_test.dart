import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/rule_matchers.dart';
import 'support/test_issue.dart';

/// A tree of lists: each item is a list of the same shape.
Schema<Object?> tree() => const Many<Object?>(Lazy(tree, name: 'Tree', maxDepth: 3));

Schema<Object?> thrower() => throw StateError('bad');

ParseContext limits({int keys = 256, int items = 10000, int issues = 100}) => ParseContext(
  policy: ContractPolicy(maxKeysPerObject: keys, maxItemsPerList: items, maxIssues: issues),
);

List<String> codes(Checked<Object?> result) => [for (final issue in result.issuesOrNull!) issue.code];

void main() {
  group('Lazy', () {
    test('parses a recursive shape within the depth', () {
      expect(
        tree().parse([
          [
            [<Object?>[]],
          ],
          <Object?>[],
        ]).isPass,
        isTrue,
      );
    });

    test('a value deeper than maxDepth is TooDeep, at the path of the value', () {
      final issue = tree()
          .parse([
            [
              [
                [<Object?>[]],
              ],
            ],
          ])
          .issuesOrNull!
          .single;
      expect(issue.kind, sameKind(const TooDeep(3)));
      expect(issue.under(.body).pointer, '/body/0/0/0/0');
    });

    test('the default maxDepth is 32', () {
      expect(const Lazy(tree, name: 'Tree').maxDepth, 32);
    });

    test('describes the shape one time, and a reference inside the shape has the name only', () {
      const reference = {
        'type': 'ref',
        'constraints': {'name': 'Tree', 'maxDepth': 3},
      };
      expect(const Lazy(tree, name: 'Tree', maxDepth: 3).describe().toData(), {
        ...reference,
        'children': {
          'shape': {
            'type': 'list',
            'children': {'item': reference},
          },
        },
      });
      expect(tree().describe().toData(), {
        'type': 'list',
        'children': {
          'item': {
            ...reference,
            'children': {
              'shape': {
                'type': 'list',
                'children': {'item': reference},
              },
            },
          },
        },
      });
    });

    test('a schema function that throws gives Unexpected', () {
      expect(causeOf(const Lazy(thrower, name: 'X').parse(1)), isA<StateError>());
    });

    test('a deeper context keeps the coercion and the policy', () {
      const context = ParseContext(coercion: .fromText, policy: ContractPolicy(maxIssues: 3));
      final deeper = context.deeper().deeper();
      expect(deeper.depth, 2);
      expect(deeper.coercion, Coercion.fromText);
      expect(deeper.policy.maxIssues, 3);
    });
  });

  group('ContractPolicy', () {
    test('has the defaults of 18', () {
      const policy = ContractPolicy();
      expect((policy.maxKeysPerObject, policy.maxItemsPerList, policy.maxIssues), (256, 10000, 100));
      expect(policy.outgoing, OutgoingPolicy.fail);
    });

    test('a list over maxItemsPerList is TooLarge, and the rule does not parse the items', () {
      final issues = const Many(Integer()).parse(['x', 'y', 'z'], context: limits(items: 2)).issuesOrNull!;
      expect(issues.single.kind, sameKind(const TooLarge(Bound(measure: .items, limit: 2))));
    });

    test('a map over maxKeysPerObject is TooLarge, and the rule does not parse the values', () {
      final issues = const MapOf(Integer()).parse({'a': 'x', 'b': 'y'}, context: limits(keys: 1)).issuesOrNull!;
      expect(issues.single.kind, sameKind(const TooLarge(Bound(measure: .items, limit: 1))));
    });

    test('a parse stops after maxIssues, and adds TooManyIssues', () {
      final result = const Many(Integer()).parse(List.filled(10, 'x'), context: limits(issues: 3));
      expect(codes(result), [...List.filled(3, 'cadence.type_mismatch'), 'cadence.too_many_issues']);
      expect(result.issuesOrNull!.last.params, {'limit': 3});
    });

    test('exactly maxIssues issues do not add TooManyIssues', () {
      final result = const Many(Integer()).parse(List.filled(3, 'x'), context: limits(issues: 3));
      expect(codes(result), List.filled(3, 'cadence.type_mismatch'));
    });

    test('nested rules keep the total bounded, with one TooManyIssues', () {
      final data = List.filled(5, List.filled(5, 'x'));
      final result = const Many(Many(Integer())).parse(data, context: limits(issues: 4));
      expect(codes(result), [...List.filled(4, 'cadence.type_mismatch'), 'cadence.too_many_issues']);
    });

    test('a map stops after maxIssues too', () {
      final data = {for (var i = 0; i < 10; i++) 'k$i': 'x'};
      expect(codes(const MapOf(Integer()).parse(data, context: limits(issues: 2))).last, 'cadence.too_many_issues');
    });
  });
}
