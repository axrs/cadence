import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<App<String, String>> build(SecurityPolicy security) => App.build<String, String>(
  routes: const [],
  root: 'root',
  work: const UnitOfWork.none(reason: 'test'),
  security: security,
);

void main() {
  group('Environment', () {
    test('fromRuntime counts as production until the runtime tells', () {
      expect(Environment.fromRuntime.resolve(), Environment.production);
      expect(Environment.fromRuntime.resolve(runtime: Environment.fromRuntime), Environment.production);
      expect(Environment.fromRuntime.resolve(runtime: Environment.local), Environment.local);
    });

    test('a known environment does not change', () {
      expect(Environment.local.resolve(runtime: Environment.production), Environment.local);
      expect(Environment.production.resolve(runtime: Environment.local), Environment.production);
    });
  });

  group('SecurityPolicy', () {
    test('strict is the default of App.build, with public problems', () {
      final app = build(const SecurityPolicy.strict()).valueOrNull!;
      expect(app.security.relaxed, isFalse);
      expect(app.security.problems, ProblemExposure.public);
      expect(app.security.environment, Environment.fromRuntime);
      expect(app.warnings, isEmpty);
      final byDefault = App.build<String, String>(
        routes: const [],
        root: 'root',
        work: const UnitOfWork.none(reason: 'test'),
      ).valueOrNull!;
      expect('${byDefault.security}', '${app.security}');
    });

    test('relaxed shows internal problems', () {
      const relaxed = SecurityPolicy.relaxed(environment: Environment.local);
      expect((relaxed.relaxed, relaxed.problems), (true, ProblemExposure.internal));
    });

    test('copyWith keeps the preset and changes the values that it gets', () {
      final copy = const SecurityPolicy.relaxed().copyWith(environment: Environment.local);
      expect((copy.relaxed, copy.problems, copy.environment), (true, ProblemExposure.internal, Environment.local));
      expect(const SecurityPolicy.strict().copyWith().environment, Environment.fromRuntime);
    });

    test('can be const', () {
      const policies = [SecurityPolicy.strict(), SecurityPolicy.relaxed(environment: Environment.local)];
      expect(policies, hasLength(2));
    });
  });

  group('App.build', () {
    test('fails for relaxed in production, also when the runtime does not tell the environment', () {
      for (final environment in [Environment.production, Environment.fromRuntime]) {
        final issue = build(SecurityPolicy.relaxed(environment: environment)).issuesOrNull!.single;
        expect(issue.pointer, '/settings/security');
        expect(issue.code, 'cadence.inconsistent');
        expect('${issue.hint}', contains('environment is production'));
      }
    });

    test('gives a warning for relaxed in local development', () {
      final app = build(const SecurityPolicy.relaxed(environment: Environment.local)).valueOrNull!;
      final warning = app.warnings.single;
      expect((warning.pointer, warning.severity), ('/settings/security', Severity.warning));
      expect('${app.describe()}', contains('SecurityPolicy.relaxed() is on'));
    });

    test('fails for internal problems in production', () {
      final issue = build(
        const SecurityPolicy.strict(problems: ProblemExposure.internal),
      ).issuesOrNull!.single;
      expect(issue.pointer, '/settings/security');
      expect(issue.params, {
        'fields': ['security.problems', 'environment'],
        'rule': 'internal_problems_in_production',
      });
    });

    test('accepts internal problems in local development, with no warning', () {
      final app = build(
        const SecurityPolicy.strict(problems: ProblemExposure.internal, environment: Environment.local),
      ).valueOrNull!;
      expect(app.warnings, isEmpty);
    });
  });
}
