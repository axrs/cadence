import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

import 'support/memory_work.dart';

void main() {
  late Root root;
  setUp(() => root = Root());

  test('App.build accepts a root that is not a D if the app has a unit of work', () {
    expect(appWith(root).work, isNotNull);
  });

  test('the work begins after the interceptors, and the handler gets the bound dependencies', () async {
    final handled = await appWith(root).handle(get('/notes/n1'));
    expect(handled.response.status, 204);
    expect(root.log, ['intercept', 'begin#1', 'handle on tx#1', 'commit#1']);
    expect(handled.trace.workId, 'req_1');
    expect(workSteps(handled.trace), ['begin', 'commit']);
  });

  test('each request gets its own work', () async {
    final app = appWith(root);
    final first = await app.handle(get('/notes/n1', 'req_1'));
    final second = await app.handle(get('/notes/n2', 'req_2'));
    expect((first.trace.workId, second.trace.workId), ('req_1', 'req_2'));
    expect(root.log.where((line) => line.startsWith('handle')), ['handle on tx#1', 'handle on tx#2']);
  });

  test('a request that fails to parse also begins a work and rolls it back', () async {
    final handled = await appWith(root).handle(get('/notes/x1'));
    expect(handled.response.status, 400);
    expect(root.log, ['intercept', 'begin#1', 'rollback#1']);
  });

  test('a request with no route gets no work', () async {
    final handled = await appWith(root).handle(get('/orders/1'));
    expect(handled.response.status, 404);
    expect(root.log, isEmpty);
    expect(handled.trace.workId, isNull);
    expect(workSteps(handled.trace), isEmpty);
  });

  test('if the work does not begin, the response is 503 and the handler does not run', () async {
    root.down = true;
    final handled = await appWith(root).handle(get('/notes/n1'));
    expect(handled.response.status, 503);
    expect(handled.trace.terminalNode, Node.isServiceAvailable);
    expect(workSteps(handled.trace), ['begin failed']);
    expect(root.log, ['intercept']);
  });

  test('if the handler throws, the work rolls back and the safety net gives 500', () async {
    final handled = await appWith(root).handle(get('/notes/nthrows'));
    expect(handled.response.status, 500);
    expect(root.log, ['intercept', 'begin#1', 'handle on tx#1', 'rollback#1']);
    expect(workSteps(handled.trace), ['begin', 'rollback']);
  });

  test('a failed rollback goes to the log, and the response does not change', () async {
    root.failRollback = true;
    final logs = <String>[];
    final handled = await appWith(root, logs: logs).handle(get('/notes/nmissing'));
    expect(handled.response.status, 404);
    expect(workSteps(handled.trace), ['begin', 'rollback failed']);
    expect(logs.single, allOf(contains('did not roll back'), contains('"workId":"req_1"')));
  });

  test('the trace Data has the work id and the work steps', () async {
    final data = (await appWith(root).handle(get('/notes/n1'))).trace.toData();
    expect(data['workId'], 'req_1');
    final steps = [for (final step in data['steps']! as List) step as Map];
    expect(steps.where((step) => step['type'] == 'work').map((step) => step['kind']), ['begin', 'commit']);
  });
}
