import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

final class Purged {
  const Purged(this.path);
  final String path;
}

/// Records `Purged` for the path parameter, unless the path is `none`.
final class PurgeHandler extends ActionHandler<String> {
  PurgeHandler(this.log);
  final List<String> log;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    log.add('handle $incoming');
    if (incoming != 'none') ctx.effects.record(Purged(incoming));
    return const Reply.noContent();
  }
}

Checked<String> readPath(RequestReader r) {
  final path = r.path('path', const TextRule());
  return r.build(() => path.value);
}

App<List<String>, List<String>> purgeApp(List<String> log) => App.build<List<String>, List<String>>(
  routes: [
    const Route.of(
      Endpoint<String>(
        name: 'Purge',
        method: HttpMethod.get,
        path: '/purge/:path',
        incoming: RequestContract<String>(name: 'IncomingPurge', read: readPath),
        authentication: .none,
        responses: {},
      ),
      PurgeHandler.new,
    ),
  ],
  root: log,
  work: const UnitOfWork.none(reason: 'a test of the shelf adapter'),
  effects: EffectHandling(
    registry: EffectRegistry([
      EffectRoute.afterCommit<Purged, List<String>>(
        handle: (effect, ctx, log) async {
          log.add('purge ${effect.path}');
          return Checked.ok;
        },
      ),
    ]),
  ),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

shelf.Request get(String path) => shelf.Request('GET', Uri.parse('http://localhost:8080$path'));

void main() {
  group('toShelf', () {
    test('returns the response first, then runs the after-response work', () async {
      final log = <String>[];
      final queue = AfterResponseQueue();
      final response = await toShelf(purgeApp(log), afterResponse: queue)(get('/purge/home'));
      expect(response.statusCode, 204);
      expect(log, ['handle home']);
      expect(queue.pending, 1);
      await queue.drain();
      expect(log, ['handle home', 'purge home']);
      expect(queue.pending, 0);
    });

    test('schedules nothing for a request with no work', () async {
      final log = <String>[];
      final queue = AfterResponseQueue();
      await toShelf(purgeApp(log), afterResponse: queue)(get('/purge/none'));
      expect(queue.pending, 0);
      expect(log, ['handle none']);
    });

    test('runs the work with its own queue if you give none', () async {
      final log = <String>[];
      await toShelf(purgeApp(log))(get('/purge/home'));
      await pumpEventQueue();
      expect(log, ['handle home', 'purge home']);
    });
  });

  group('AfterResponseQueue', () {
    test('starts each work in a later event', () async {
      final log = <String>[];
      final queue = AfterResponseQueue()..schedule(() async => log.add('work'));
      expect(log, isEmpty);
      await queue.drain();
      expect(log, ['work']);
    });

    test('drain waits for the works that start during the wait', () async {
      final log = <String>[];
      final queue = AfterResponseQueue();
      queue.schedule(() async {
        log.add('first');
        queue.schedule(() async => log.add('second'));
      });
      await queue.drain();
      expect(log, ['first', 'second']);
      expect(queue.toString(), 'AfterResponseQueue(0 pending)');
    });

    test('drain waits for a slow work, and a timeout can limit the wait', () async {
      final gate = Completer<void>();
      final queue = AfterResponseQueue()..schedule(() => gate.future);
      await pumpEventQueue();
      expect(queue.pending, 1);
      await expectLater(queue.drain().timeout(const Duration(milliseconds: 10)), throwsA(isA<TimeoutException>()));
      gate.complete();
      await queue.drain();
      expect(queue.pending, 0);
    });

    test('drain does not throw for a work that throws', () async {
      final errors = <Object>[];
      await runZonedGuarded(() async {
        final queue = AfterResponseQueue()..schedule(() async => throw StateError('broken'));
        await queue.drain();
        expect(queue.pending, 0);
      }, (error, _) => errors.add(error));
      expect(errors.single, isA<StateError>());
    });
  });
}
