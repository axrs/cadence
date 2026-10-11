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

  test('builds the app one time, and provides it with its types and as ProvidedApp', () async {
    var builds = 0;
    final seen = <App<Object?, Object?>>[];
    Response route(RequestContext context) {
      final typed = context.read<App<String, String>>();
      expect(identical(context.read<ProvidedApp>().app, typed), isTrue);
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
    expect((await get()).$1, 200);
    expect((await get()).$1, 200);
    expect(builds, 1);
    expect(identical(seen.first, seen.last), isTrue);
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
    for (var i = 0; i < 2; i++) {
      final (status, body, type) = await get();
      expect((status, type), (503, 'application/problem+json'));
      expect(jsonDecode(body), {'type': 'about:blank', 'title': 'Service Unavailable', 'status': 503});
    }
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
