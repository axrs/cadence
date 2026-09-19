import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// The result of [schema] for [data] from [source]: the value, or the code of the one issue.
Object? read(Schema<Object?> schema, Object? data, IssueSource source, {bool textBody = false}) =>
    switch (schema.parse(data, context: ParseContext.forSource(source, textBody: textBody))) {
      Pass(:final value) => value,
      Fail(:final issues) => issues.single.code,
    };

void main() {
  group('Coercion.forSource', () {
    // Each row: the source, and its coercion.
    const table = <(IssueSource, Coercion)>[
      (IssueSource.path, Coercion.fromText),
      (IssueSource.query, Coercion.fromText),
      (IssueSource.header, Coercion.fromText),
      (IssueSource.cookie, Coercion.fromText),
      (IssueSource.body, Coercion.strict),
      (IssueSource.store, Coercion.store),
      (IssueSource.auth, Coercion.strict),
      (IssueSource.resource, Coercion.strict),
      (IssueSource.upstream, Coercion.strict),
      (IssueSource.internal, Coercion.strict),
    ];

    for (final (source, coercion) in table) {
      test('${source.name} uses ${coercion.name}', () => expect(Coercion.forSource(source), coercion));
    }

    test('each source has a row in the table', () {
      expect(table.map((row) => row.$1).toSet(), IssueSource.values.toSet());
    });

    test('a body with only texts, for example a form, uses fromText', () {
      expect(Coercion.forSource(IssueSource.body, textBody: true), Coercion.fromText);
      expect(Coercion.forSource(IssueSource.query, textBody: true), Coercion.fromText);
    });

    test('ParseContext.forSource keeps the policy, and starts at depth 0', () {
      const policy = ContractPolicy(maxIssues: 3);
      final context = ParseContext.forSource(IssueSource.path, policy: policy);
      expect((context.coercion, context.policy, context.depth, context.row), (Coercion.fromText, policy, 0, null));
    });
  });

  group('the same rule in each source', () {
    const textSources = [IssueSource.path, IssueSource.query, IssueSource.header, IssueSource.cookie];

    // Each row: the rule, the text, and the value that a text source gives.
    final table = <(String, Schema<Object?>, String, Object?)>[
      ('Integer', const Integer(), '7', 7),
      ('Number', const Number(), '2.5', 2.5),
      ('Flag', const Flag(), 'true', true),
      ('csv Many', const Many(Integer(), csv: true), '1,2,3', [1, 2, 3]),
      ('TextRule', const TextRule(), '7', '7'),
      ('Timestamp', const Timestamp(), '2026-12-07T09:30:00Z', DateTime.utc(2026, 12, 7, 9, 30)),
    ];

    for (final (name, schema, text, value) in table) {
      for (final source in textSources) {
        test('$name reads "$text" from the ${source.name}', () => expect(read(schema, text, source), value));
      }
    }

    test('a JSON body does not change a text into a number, a flag or a list', () {
      expect(read(const Integer(), '7', IssueSource.body), 'cadence.type_mismatch');
      expect(read(const Number(), '2.5', IssueSource.body), 'cadence.type_mismatch');
      expect(read(const Flag(), 'true', IssueSource.body), 'cadence.type_mismatch');
      expect(read(const Many(Integer(), csv: true), '1,2', IssueSource.body), 'cadence.type_mismatch');
    });

    test('a JSON body reads the values of their own types', () {
      expect(read(const Integer(), 7, IssueSource.body), 7);
      expect(read(const Flag(), true, IssueSource.body), true);
      expect(read(const Timestamp(), '2026-12-07T09:30:00Z', IssueSource.body), DateTime.utc(2026, 12, 7, 9, 30));
    });

    test('a form body reads texts like the query', () {
      expect(read(const Integer(), '7', IssueSource.body, textBody: true), 7);
      expect(read(const Flag(), 'false', IssueSource.body, textBody: true), false);
    });

    test('a text source does not read a text that is not the type', () {
      expect(read(const Integer(), '7.5', IssueSource.query), 'cadence.type_mismatch');
      expect(read(const Flag(), 'yes', IssueSource.query), 'cadence.type_mismatch');
    });
  });
}
