import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/memory_work.dart';

final now = DateTime.utc(2026, 12, 7, 12);

WorkOptions resolve({
  WorkOptions? route,
  WorkOptions app = const WorkOptions(),
  HttpMethod? method,
  DateTime? deadline,
}) => WorkOptions.resolve(route: route, app: app, method: method ?? HttpMethod.post, deadline: deadline, now: now);

/// The note `work.options` of the trace.
Object? optionsNote(DecisionTrace trace) =>
    trace.steps.whereType<NoteRecorded>().singleWhere((step) => step.key == 'work.options').value;

void main() {
  group('WorkOptions.resolve', () {
    test('the defaults are the scope request, with no isolation and no timeout', () {
      expect(resolve(), const WorkOptions(scope: .request, readOnly: false));
      expect((resolve().isolation, resolve().timeout), (null, null));
    });

    for (final (method, readOnly) in [
      (HttpMethod.get, true),
      (HttpMethod.head, true),
      (HttpMethod.query, true),
      (HttpMethod.delete, false),
    ]) {
      test('the default of read-only for ${method.value} is $readOnly', () {
        expect(resolve(method: method).readOnly, readOnly);
      });
    }

    test('each option of the route replaces the option of the app, and a null option does not', () {
      final options = resolve(
        route: const WorkOptions(isolation: .serializable),
        app: const WorkOptions(isolation: .readCommitted, timeout: Duration(seconds: 2), readOnly: true),
      );
      expect(options.isolation, Isolation.serializable);
      expect(options.timeout, const Duration(seconds: 2));
      expect(options.readOnly, isTrue, reason: 'the app option comes before the default of POST');
      expect(resolve(route: const WorkOptions(readOnly: false), method: HttpMethod.get).readOnly, isFalse);
    });

    test('the deadline of the request makes the timeout shorter', () {
      final soon = now.add(const Duration(milliseconds: 500));
      expect(
        resolve(
          app: const WorkOptions(timeout: Duration(seconds: 2)),
          deadline: soon,
        ).timeout,
        const Duration(milliseconds: 500),
      );
      expect(
        resolve(
          app: const WorkOptions(timeout: Duration(milliseconds: 100)),
          deadline: soon,
        ).timeout,
        const Duration(milliseconds: 100),
      );
      expect(resolve(deadline: soon).timeout, const Duration(milliseconds: 500));
      expect(resolve(deadline: now.subtract(const Duration(seconds: 1))).timeout, Duration.zero);
    });
  });

  test('toData leaves out the null options', () {
    expect(const WorkOptions().toData(), isEmpty);
    expect(
      const WorkOptions(
        scope: .request,
        isolation: .repeatableRead,
        readOnly: true,
        timeout: Duration(seconds: 1),
      ).toData(),
      {'scope': 'request', 'isolation': 'repeatableRead', 'readOnly': true, 'timeoutMs': 1000},
    );
  });

  group('the engine', () {
    late Root root;
    setUp(() => root = Root());

    group('with options of the app and of the route', () {
      late Handled handled;
      setUp(() async {
        final app = appWith(
          root,
          workDefaults: const WorkOptions(isolation: .readCommitted),
          routeWork: const WorkOptions(timeout: Duration(seconds: 3)),
        );
        handled = await app.handle(get('/notes/n1'));
      });

      test('gives the resolved options to begin', () {
        expect(handled.response.status, 204);
        expect(
          root.options.single,
          const WorkOptions(scope: .request, isolation: .readCommitted, readOnly: true, timeout: Duration(seconds: 3)),
        );
      });

      test('notes the resolved options in the trace', () {
        expect(optionsNote(handled.trace), {
          'scope': 'request',
          'isolation': 'readCommitted',
          'readOnly': true,
          'timeoutMs': 3000,
        });
      });
    });

    test('the route can make a GET work that writes', () async {
      await appWith(root, routeWork: const WorkOptions(readOnly: false)).handle(get('/notes/n1'));
      expect(root.options.single.readOnly, isFalse);
    });

    test('the deadline of the request limits the timeout that begin gets', () async {
      final deadline = DateTime.now().toUtc().add(const Duration(seconds: 30));
      await appWith(root, workDefaults: const WorkOptions(timeout: Duration(minutes: 5))).handle(
        get('/notes/n1', 'req_1', deadline),
      );
      expect(root.options.single.timeout, lessThanOrEqualTo(const Duration(seconds: 30)));
      expect(root.options.single.timeout, greaterThan(const Duration(seconds: 25)));
    });
  });

  group('App.build', () {
    Route<Object?, Deps> route(String name, WorkOptions work) => Route.of(
      Endpoint<String>(
        name: name,
        method: HttpMethod.get,
        path: '/$name/:id',
        incoming: const RequestContract<String>(name: 'IncomingNote', read: readId),
        authentication: .none,
        responses: const {},
      ),
      NoteHandler.new,
      work: work,
    );

    test('refuses the scope attempt on each route and in the defaults, with all issues', () {
      final root = Root();
      final built = App.build<Root, Deps>(
        routes: [
          route('Jobs', const WorkOptions(scope: .attempt)),
          route('More', const WorkOptions(scope: .attempt)),
          route('Fine', const WorkOptions(scope: .request)),
        ],
        root: root,
        work: memoryWork(root),
        workDefaults: const WorkOptions(scope: .attempt),
      );
      final issues = built.issuesOrNull!;
      expect(issues.map((issue) => issue.pointer), ['/settings/workDefaults', '/routes/Jobs', '/routes/More']);
      expect(issues.map((issue) => issue.code), everyElement('cadence.not_one_of'));
      expect('${issues.first.hint}', contains('jobs only'));
    });

    test('accepts the scope request', () {
      final root = Root();
      final built = App.build<Root, Deps>(
        routes: [route('Fine', const WorkOptions(scope: .request))],
        root: root,
        work: memoryWork(root),
      );
      expect(built.valueOrNull?.routes.single.work?.scope, WorkScope.request);
    });
  });
}
