/// Tests that the app builds on each root of `cadence.yaml`, as the `cadence` command builds it.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cqrs_service/cqrs_service.dart';
import 'package:cqrs_service/roots.dart';
import 'package:test/test.dart';

void main() {
  for (final (name, rootOf) in [('toolingRoot', toolingRoot), ('devRoot', devRoot)]) {
    test('the app builds on $name of cadence.yaml, with the settings of cadence dev', () {
      final built = buildTodoApp(
        rootOf(),
        auth: MkAuthenticator<TodoDeps>.anonymous(),
        security: const SecurityPolicy.relaxed(environment: .local),
      );
      expect(built.issuesOrNull, isNull);
    });
  }

  test('devToolRoutes build with the routes of the app in a local environment', () {
    final built = buildTodoApp(toolingRoot()).valueOrNull!;
    final tools = App.build<Object?, Object?>(
      routes: devToolRoutes<Object?>(built.routes, traces: RingBufferTraceStore(), explain: built.explain),
      root: null,
      work: const UnitOfWork.none(reason: 'no store'),
      security: const SecurityPolicy.strict(environment: .local),
    );
    expect(tools.issuesOrNull, isNull);
  });
}
