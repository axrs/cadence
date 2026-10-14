import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final class SkuTaken extends DomainIssue {
  const SkuTaken();

  static const info = IssueInfo<SkuTaken>('shop.sku_taken', status: 409);

  @override
  IssueInfo<SkuTaken> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

final class Closed extends DomainIssue {
  const Closed();

  static const info = IssueInfo<Closed>('shop.closed', status: 409);

  @override
  IssueInfo<Closed> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id());
}

/// The id of the request decides the reply.
final class _Handler extends ActionHandler<String> {
  _Handler(Object? _);

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (incoming) {
    'declared' => Reply.fail(const SkuTaken()),
    'undeclared' => Reply.fail(const Closed()),
    'both' => Reply.reject(Issues.single(const SkuTaken()) + Issues.single(const Closed())),
    'missing' => Reply.fail(const NotFound('item', 'missing')),
    _ => const Reply.noContent(),
  };
}

const route = Route<Object?, Object?>.of(
  Endpoint<String>(
    name: 'TakeItem',
    method: HttpMethod.get,
    path: '/items/:id',
    incoming: RequestContract<String>(name: 'IncomingTakeItem', read: _readId),
    authentication: Authentication.none,
    responses: {204: ResponseSpec.empty()},
    issues: {SkuTaken.info},
  ),
  _Handler.new,
);

void main() {
  late MkLogger logs;
  late MkMetrics metrics;
  late MkApp<Object?> app;

  setUp(() {
    logs = MkLogger();
    metrics = MkMetrics();
    app = MkApp<Object?>(
      routes: [route],
      dependencies: null,
      work: const UnitOfWork.none(reason: 'a test of the undeclared issues'),
      observability: Observability(
        logs: LogPolicy(outputs: [logs.output]),
        metrics: metrics,
      ),
      strict: false,
    );
  });

  Iterable<LogRecord> warnings() => logs.records.where((record) => record.message.contains('does not declare'));

  test('a declared issue gives no note, no metric and no log', () async {
    final res = await app.send(MkRequest.get('/items/declared'));
    expect(res, hasStatus(409));
    expect(app.sent.single.trace, isNot(hasNote('issues.undeclared')));
    expect(metrics, isNot(hasMeter('cadence.issues.undeclared')));
    expect(warnings(), isEmpty);
  });

  test('an undeclared issue gives a note, a metric and one warning, and the same response', () async {
    final res = await app.send(MkRequest.get('/items/undeclared'));
    expect(res, allOf(hasStatus(409), hasIssue(code: 'shop.closed')));
    expect(app.sent.single.trace, hasNote('issues.undeclared', 'shop.closed'));
    expect(
      metrics,
      hasMeter('cadence.issues.undeclared', count: 1, dimensions: {'endpoint': 'TakeItem', 'code': 'shop.closed'}),
    );
    expect(warnings().single, hasLog(level: LogLevel.warn, fields: {'endpoint': 'TakeItem', 'code': 'shop.closed'}));
  });

  test('writes one warning for each endpoint and code, and counts each response', () async {
    await app.send(MkRequest.get('/items/undeclared'));
    await app.send(MkRequest.get('/items/undeclared'));
    await app.send(MkRequest.get('/items/missing'));
    expect(warnings().map((record) => record.fields['code']), ['shop.closed', NotFound.info.code]);
    expect(
      metrics,
      hasMeter('cadence.issues.undeclared', count: 2, dimensions: {'endpoint': 'TakeItem', 'code': 'shop.closed'}),
    );
  });

  test('names only the undeclared codes of a response with more issues', () async {
    await app.send(MkRequest.get('/items/both'));
    final trace = app.sent.single.trace;
    expect(trace, hasNote('issues.undeclared', 'shop.closed'));
    expect(trace, isNot(hasNote('issues.undeclared', 'shop.sku_taken')));
  });

  test('does not compare the implied issues or a response with no endpoint', () async {
    await app.send(MkRequest.get('/items/x').accept('text/x-none'));
    await app.send(MkRequest.get('/nothing'));
    expect(metrics, isNot(hasMeter('cadence.issues.undeclared')));
    expect(warnings(), isEmpty);
  });
}
