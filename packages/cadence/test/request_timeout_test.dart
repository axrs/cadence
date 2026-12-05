import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/memory_work.dart' show Deps, Root, memoryWork;

Checked<String> readMode(RequestReader r) {
  final mode = r.path('mode', const TextRule());
  return r.build(() => mode.value);
}

/// The wait of a slow handler. It is longer than each timeout of the tests.
const slow = Duration(milliseconds: 60);

/// A handler that does what the path tells:
///
/// - `fast`: answers at once, and notes its deadline.
/// - `slow`: waits, and then saves in its work.
/// - `throws`: waits, and then throws.
final class TimedHandler extends ActionHandler<String> {
  TimedHandler(this.deps);
  final Deps deps;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    switch (incoming) {
      case 'fast':
        ctx.note('test.deadline', ctx.deadline?.toIso8601String());
        return const Reply.noContent();
      case 'slow':
        await Future<void>.delayed(slow);
        deps.root.late.add(deps.save('late'));
      case 'throws':
        await Future<void>.delayed(slow);
        throw StateError('late error');
    }
    return const Reply.noContent();
  }
}

Route<Object?, Deps> route({Duration? timeout}) => Route.of(
  Endpoint<String>(
    name: 'Run',
    method: HttpMethod.get,
    path: '/run/:mode',
    incoming: const RequestContract<String>(name: 'IncomingRun', read: readMode),
    authentication: .none,
    responses: const {},
    timeouts: Timeouts(request: timeout),
  ),
  TimedHandler.new,
);

App<Root, Deps> app(
  Root root, {
  Duration? endpointTimeout,
  Duration appTimeout = const Duration(seconds: 30),
  CommitWhen? commitWhen,
  List<String>? logs,
}) => App.build<Root, Deps>(
  routes: [route(timeout: endpointTimeout)],
  root: root,
  work: memoryWork(root),
  commitWhen: commitWhen,
  security: SecurityPolicy.strict(
    limits: RequestLimits.standard(timeouts: Timeouts(request: appTimeout)),
  ),
  observability: Observability(logs: LogPolicy.json(write: logs?.add ?? (_) {}, summary: false)),
).valueOrNull!;

RawRequest get(String path, {DateTime? deadline}) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: RequestMeta(requestId: const RequestId('req_1'), source: 'test', deadline: deadline),
);

Map<Object?, Object?> issueOf(RawResponse response) =>
    ((jsonDecode(utf8.decode(response.body.bytes!)) as Map)['issues'] as List).single as Map;

Object? noteOf(DecisionTrace trace, String key) =>
    trace.steps.whereType<NoteRecorded>().lastWhere((step) => step.key == key).value;

void main() {
  late Root root;
  setUp(() => root = Root());

  test('a request slower than the timeout of the endpoint gives 504, and the work rolls back', () async {
    final handled = await app(root, endpointTimeout: const Duration(milliseconds: 10)).handle(get('/run/slow'));
    expect(handled.response.status, 504);
    expect(issueOf(handled.response), {
      'code': 'cadence.deadline_exceeded',
      'source': 'internal',
      'message': 'The request took too long',
    });
    expect(handled.trace.terminalNode, Node.handle);
    expect(noteOf(handled.trace, 'deadline.passed'), isA<String>());
    expect(root.log, ['begin#1', 'rollback#1']);
  });

  test('a store call of the handler after the deadline is refused', () async {
    await app(root, endpointTimeout: const Duration(milliseconds: 10)).handle(get('/run/slow'));
    await Future<void>.delayed(slow * 2);
    expect(root.late.single, isA<Fail<void>>());
    expect(root.log, ['begin#1', 'rollback#1']);
  });

  test('after the deadline, a policy that always commits does not commit', () async {
    final handled = await app(
      root,
      endpointTimeout: const Duration(milliseconds: 10),
      commitWhen: Commit.always(),
    ).handle(get('/run/slow'));
    expect(handled.response.status, 504);
    expect(root.log, ['begin#1', 'rollback#1']);
  });

  test('timeoutsOf takes the field of the endpoint, then the field of the app, then the standard value', () {
    const limits = RequestLimits.standard(timeouts: Timeouts(request: Duration(seconds: 9)));
    const endpoint = Endpoint.get(
      '/a',
      name: 'GetA',
      incoming: RequestContract(name: 'IncomingA', read: _nothingOf),
      authentication: .none,
      timeouts: Timeouts(write: Duration(seconds: 2)),
      responses: {204: ResponseSpec.empty()},
    );
    expect(
      limits.timeoutsOf(endpoint),
      const Timeouts(request: Duration(seconds: 9), bodyIdle: Duration(seconds: 30), write: Duration(seconds: 2)),
    );
  });

  test('the timeout of the app applies to an endpoint with no timeout', () async {
    final handled = await app(root, appTimeout: const Duration(milliseconds: 10)).handle(get('/run/slow'));
    expect(handled.response.status, 504);
  });

  test('the timeout of the endpoint replaces the timeout of the app', () async {
    final handled = await app(
      root,
      endpointTimeout: const Duration(seconds: 5),
      appTimeout: const Duration(milliseconds: 10),
    ).handle(get('/run/slow'));
    expect(handled.response.status, 204);
    expect(root.log, ['begin#1', 'save late on tx#1', 'commit#1']);
  });

  test('a deadline of the runtime that comes first replaces the timeout', () async {
    final deadline = DateTime.now().toUtc().add(const Duration(milliseconds: 10));
    final handled = await app(root).handle(get('/run/slow', deadline: deadline));
    expect(handled.response.status, 504);
    expect(noteOf(handled.trace, 'deadline.passed'), deadline.toIso8601String());
  });

  test('the handler and the work get the deadline of the request', () async {
    final before = DateTime.now().toUtc();
    final handled = await app(root, endpointTimeout: const Duration(seconds: 5)).handle(get('/run/fast'));
    expect(handled.response.status, 204);
    final deadline = DateTime.parse(noteOf(handled.trace, 'test.deadline')! as String);
    // The engine reads the time after `before`, so the deadline is 5 seconds or a little more after `before`.
    expect(deadline.difference(before).inMilliseconds, inInclusiveRange(5000, 6000));
    expect(root.options.single.timeout!.inMilliseconds, inInclusiveRange(4000, 5000));
  });

  test('an exception after the deadline goes to the log, and does not change the response', () async {
    final logs = <String>[];
    final handled = await app(
      root,
      endpointTimeout: const Duration(milliseconds: 10),
      logs: logs,
    ).handle(get('/run/throws'));
    expect(handled.response.status, 504);
    await Future<void>.delayed(slow * 2);
    final line = jsonDecode(logs.singleWhere((line) => line.contains('handler.threw'))) as Map;
    expect(line['afterResponse'], isTrue);
  });
}

Checked<Object?> _nothingOf(RequestReader r) => r.build(() => null);
