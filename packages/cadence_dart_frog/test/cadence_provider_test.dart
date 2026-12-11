import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart' hide RequestContext;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:dart_frog/dart_frog.dart';
import 'package:test/test.dart';

Checked<App<String, String>> _app() => App.build<String, String>(
  routes: const [],
  root: 'root',
  work: const UnitOfWork.none(reason: 'no store'),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
);

void main() {
  late HttpServer server;
  late HttpClient client;

  Future<void> start(Handler handler) async {
    server = await serve(handler, 'localhost', 0);
    client = HttpClient();
  }

  tearDown(() async {
    client.close(force: true);
    await server.close(force: true);
  });

  Future<(int, String, String?)> get() async {
    final response = await (await client.get('localhost', server.port, '/')).close();
    return (response.statusCode, await utf8.decodeStream(response), response.headers.contentType?.mimeType);
  }

  group('with two requests', () {
    late int builds;
    late List<App<Object?, Object?>> seen;
    late List<bool> same;
    setUp(() async {
      builds = 0;
      seen = [];
      same = [];
      Response route(RequestContext context) {
        final typed = context.read<App<String, String>>();
        same.add(identical(context.read<ProvidedApp>().app, typed));
        seen.add(typed);
        return Response(body: 'ok');
      }

      await start(
        route.use(
          cadenceProvider(() {
            builds++;
            return _app();
          }),
        ),
      );
      expect([(await get()).$1, (await get()).$1], [200, 200]);
    });

    test('builds the app one time', () {
      expect(builds, 1);
      expect(identical(seen.first, seen.last), isTrue);
    });

    test('provides the app with its types and as ProvidedApp', () {
      expect(same, [true, true]);
    });
  });

  test('a failed build gives 503 to each request, and the issues go to onFail one time', () async {
    final failed = <Issues>[];
    var routed = 0;
    await start(
      ((RequestContext _) {
        routed++;
        return Response();
      }).use(
        cadenceProvider<String, String>(
          () => Fail(Issues.single(const Required(), hint: const Because('no database'))),
          onFail: failed.add,
        ),
      ),
    );
    final answers = [await get(), await get()];
    expect(answers.map((answer) => (answer.$1, answer.$3)), everyElement((503, 'application/problem+json')));
    expect(
      answers.map((answer) => jsonDecode(answer.$2)),
      everyElement({'type': 'about:blank', 'title': 'Service Unavailable', 'status': 503}),
    );
    expect(failed.single.single.code, 'cadence.required');
    expect(routed, 0);
  });

  test('a build that throws gives 503, and onFail gets Unexpected', () async {
    final failed = <Issues>[];
    await start(
      ((RequestContext _) => Response()).use(
        cadenceProvider<String, String>(() => throw StateError('broken'), onFail: failed.add),
      ),
    );
    expect((await get()).$1, 503);
    expect(failed.single.single.kind, isA<Unexpected>());
  });
}
