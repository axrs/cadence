import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/memory_work.dart';

final class Config {
  const Config(this.name);
  final String name;
}

final class ConfigHandler extends ActionHandler<String> {
  ConfigHandler(this.config);
  final Config config;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    ctx.note('config', config.name);
    return const Reply.noContent();
  }
}

const route = Route<Object?, Config>.of(
  Endpoint<String>(
    name: 'GetNote',
    method: HttpMethod.get,
    path: '/notes/:id',
    incoming: RequestContract<String>(name: 'IncomingGetNote', read: readId),
    authentication: .none,
    responses: {},
  ),
  ConfigHandler.new,
);

Checked<App<Config, Config>> build({UnitOfWork<Config, Config>? work}) => App.build<Config, Config>(
  routes: [route],
  root: const Config('proxy'),
  work: work,
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
);

List<Object?> notes(DecisionTrace trace, String key) => [
  for (final step in trace.steps)
    if (step case NoteRecorded(key: final found, :final value) when found == key) value,
];

void main() {
  test('an app with no work builds, with a warning at /settings/work', () {
    final warning = build().valueOrNull!.warnings.single;
    expect(
      (warning.code, warning.at.pointer, warning.severity),
      ('cadence.required', '/settings/work', Severity.warning),
    );
    expect((warning.hint! as Because).reason, contains('UnitOfWork.none(reason:)'));
  });

  test('UnitOfWork.none stops the warning', () {
    expect(build(work: const UnitOfWork.none(reason: 'stateless proxy')).valueOrNull!.warnings, isEmpty);
  });

  group('with UnitOfWork.none', () {
    late Handled handled;
    setUp(() async {
      final app = build(work: const UnitOfWork.none(reason: 'stateless proxy')).valueOrNull!;
      handled = await app.handle(get('/notes/n1'));
    });

    test('a request runs with the root', () {
      expect(handled.response.status, 204);
      expect(notes(handled.trace, 'config'), ['proxy']);
    });

    test('the trace has the reason', () {
      expect(notes(handled.trace, 'work.none'), ['stateless proxy']);
    });

    test('the trace has no work id, no work steps and no settle', () {
      expect(handled.trace.workId, isNull);
      expect(handled.trace.steps.whereType<WorkEvent>(), isEmpty);
      expect(handled.trace.steps.whereType<NodeVisited>().map((step) => step.node), isNot(contains(Node.settle)));
    });
  });

  test('UnitOfWork.none still needs unbound if the root is not a D', () {
    final result = App.build<Root, Deps>(
      routes: [],
      root: Root(),
      work: const UnitOfWork.none(reason: 'no store'),
    );
    expect(result.issuesOrNull!.single.at.pointer, '/settings/unbound');
  });

  test('UnitOfWork.none has no unbound function, and does not begin a work', () async {
    const none = UnitOfWork<Config, Config>.none(reason: 'stateless proxy');
    expect((none.unbound, none.toString()), (null, 'UnitOfWork.none(stateless proxy)'));
    final begun = await none.begin(const Config('proxy'), requestId: 'req_1');
    expect(begun.issuesOrNull!.single.kind, isA<Unexpected>());
  });
}
