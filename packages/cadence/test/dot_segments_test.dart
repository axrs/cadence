import 'package:cadence/cadence.dart';
import 'package:cadence/src/http/dot_segments.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<String> readName(RequestReader r) {
  final name = r.path('name', const TextRule());
  return r.build(() => name.value);
}

/// The names that the handler got.
final handled = <String>[];

/// The paths that the interceptor saw.
final intercepted = <String>[];

final class NameHandler extends ActionHandler<String> {
  const NameHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    handled.add(incoming);
    return const Reply.noContent();
  }
}

/// An interceptor that records the path of each request.
final class Recorder implements Interceptor<String> {
  const Recorder();

  @override
  Future<RawResponse> intercept(Exchange<String> exchange, Next<String> next) {
    intercepted.add(exchange.request.uri.path);
    return next(exchange);
  }
}

Endpoint<String> endpoint(String name, String path) => Endpoint<String>(
  name: name,
  method: HttpMethod.get,
  path: path,
  incoming: RequestContract<String>(name: 'Incoming$name', read: readName),
  authentication: .none,
  responses: const {204: ResponseSpec.empty()},
);

final routes = <Route<Object?, String>>[
  Route.of(endpoint('GetFile', '/files/:name'), (_) => const NameHandler()),
  Route.of(endpoint('Forward', '/forward/:name'), (_) => const NameHandler(), allowDotSegments: true),
];

MkApp<String> app({SecurityPolicy security = const SecurityPolicy.strict()}) => MkApp<String>(
  routes: routes,
  deps: 'deps',
  security: security,
  interceptors: const [Recorder()],
);

/// The answer of the `has_dot_segments` node in the trace of [res], or `null` if the trace does not have it.
Answer? dotAnswer(MkResponse res) => [
  for (final step in res.trace.steps.whereType<NodeVisited>())
    if (step.node == .hasDotSegments) step.answer,
].firstOrNull;

void main() {
  setUp(() {
    handled.clear();
    intercepted.clear();
  });

  group('hasDotSegment', () {
    for (final path in [
      '/a/../b',
      '/a/./b',
      '/a/.../b',
      '/a/..../b',
      '/..',
      '/a/b/.',
      '/a/%2e%2e/b',
      '/a/%2E%2E/b',
      '/a/%2E./b',
      '/a/.%2e/b',
      r'/a\..\b',
      '/a/%5C..%5Cb',
      '/a/%5c...',
      '/a/..%2Fb',
    ]) {
      test('finds the segment of only dots in $path, also encoded and with a backslash', () {
        expect(hasDotSegment(path), isTrue);
      });
    }

    for (final path in [
      '/',
      '',
      '/a..b',
      '/file.txt',
      '/.well-known/openid-configuration',
      '/a/..b',
      '/a/b../c',
      '/v1.2/notes',
      '/a/%252e%252e/b',
      '/a/%2e%2ex',
      '/a/%41',
    ]) {
      test('accepts "$path", whose segments have dots and other characters', () {
        expect(hasDotSegment(path), isFalse);
      });
    }
  });

  group('has_dot_segments', () {
    for (final path in [
      '/files/...',
      '/files/%2e%2e%2e',
      '/files/%2E.%2e',
      '/files/..%5Cetc',
      '/files/%5c..',
      '/files/a%5C...%5Cb',
      '/files/..%2Fetc',
    ]) {
      test('refuses the dot segment of $path with 400 at the path', () async {
        final res = await app().send(MkRequest.get(path));

        expect(res, hasStatus(400));
        expect(res, hasIssue(code: 'cadence.malformed', source: 'path', pointer: '/path', params: {'format': 'path'}));
        expect(res.trace, haltedAt(.hasDotSegments));
        expect(dotAnswer(res), Answer.yes);
      });

      test('refuses the dot segment of $path before the interceptors and the handler', () async {
        await app().send(MkRequest.get(path));
        expect(intercepted, isEmpty);
        expect(handled, isEmpty);
      });
    }

    for (final path in ['/files/../files/a.txt', '/files/./a.txt', '/files/%2e%2e/files/a.txt']) {
      test('Dart removes . and .. when it parses $path, so the route of the result answers', () async {
        // Each runtime parses the target of the request with `Uri.parse`. The engine never sees these segments.
        final res = await app().send(MkRequest.get(path));

        expect(res, hasStatus(204));
        expect(dotAnswer(res), isNull);
        expect(handled, ['a.txt']);
      });
    }

    for (final name in ['a..b', 'file.txt', '.well-known', '..b', 'b..']) {
      test('accepts the segment $name, which has dots and other characters, and does not show the node', () async {
        final res = await app().send(MkRequest.get('/files/$name'));

        expect(res, hasStatus(204));
        expect(dotAnswer(res), isNull);
        expect(handled, [name]);
      });
    }

    test('SecurityPolicy.relaxed() refuses too', () async {
      final res = await app(
        security: const SecurityPolicy.relaxed(environment: .local),
      ).send(MkRequest.get('/files/...'));
      expect(res, hasStatus(400));
      expect(res.trace, haltedAt(.hasDotSegments));
    });

    test('a path that matches no route gets 400, not 404', () async {
      final res = await app().send(MkRequest.get('/nothing/.../here'));
      expect(res, hasStatus(400));
      expect(res.trace, haltedAt(.hasDotSegments));
      expect(res.trace, visited([.routeMatched, .hasDotSegments]));
    });

    for (final method in [HttpMethod.post, HttpMethod.options, HttpMethod.trace]) {
      test('${method.value}, which the route does not allow, gets 400, not 405', () async {
        final res = await app().send(MkRequest(method, '/files/...'));

        expect(res, hasStatus(400));
        expect(res.trace, haltedAt(.hasDotSegments));
      });
    }

    test('a preflight with a dot segment gets 400', () async {
      final res =
          await app(
            security: const SecurityPolicy.strict(cors: Cors.allow(origins: {'https://shop.example'})),
          ).send(
            MkRequest(
              HttpMethod.options,
              '/files/...',
            ).header('origin', 'https://shop.example').header('access-control-request-method', 'GET'),
          );
      expect(res, hasStatus(400));
      expect(res.trace, haltedAt(.hasDotSegments));
    });

    test('Route.allowDotSegments accepts a dot segment on its route only', () async {
      final shop = app();
      final forwarded = await shop.send(MkRequest.get('/forward/...'));
      expect(forwarded, hasStatus(204));
      expect(dotAnswer(forwarded), Answer.skipped);
      expect(handled, ['...']);
      expect(intercepted, ['/forward/...']);
      expect(await shop.send(MkRequest.get('/files/...')), hasStatus(400));
    });

    group('RequestLimits.allowDotSegments', () {
      MkApp<String> allowing() =>
          app(security: const SecurityPolicy.strict(limits: RequestLimits.standard(allowDotSegments: true)));

      test('turns the check off', () async {
        final res = await allowing().send(MkRequest.get('/files/...'));

        expect(res, hasStatus(204));
        expect(dotAnswer(res), isNull);
        expect(handled, ['...']);
      });

      test('gives 404 for a path that matches no route', () async {
        expect(await allowing().send(MkRequest.get('/nothing/...')), hasStatus(404));
      });

      test('gives a warning from App.build', () {
        expect(
          allowing().warnings.map((warning) => (warning.hint! as Because).reason),
          contains(startsWith('security.limits: RequestLimits.allowDotSegments is true')),
        );
      });
    });

    test('the default app gives no warning about dot segments', () {
      expect(
        app().warnings.map((warning) => (warning.hint! as Because).reason),
        isNot(contains(contains('allowDotSegments'))),
      );
    });
  });
}
