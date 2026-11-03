import 'dart:io';

import 'package:cadence/cadence.dart' hide RequestContext;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:dart_frog/dart_frog.dart' as frog;
import 'package:showcase_service/showcase_service.dart';

/// Serves the app with dart_frog on a local port, and sends each request through a real HTTP connection.
///
/// It is a copy of the adapter of the conformance test of `cadence_dart_frog`. The client does not add
/// `accept-encoding` and does not follow a redirect. The subclass gives the handler of dart_frog.
abstract base class DartFrogAdapter implements AdapterUnderTest {
  HttpServer? _server;
  final HttpClient _client = HttpClient()..autoUncompress = false;

  /// The queue of the work after each response, for example the delivery of an effect.
  final queue = AfterResponseQueue();

  /// Gives the handler of dart_frog that `cadenceProvider` wraps.
  frog.Handler get handler;

  /// The headers that `dart:io` and dart_frog add to each response.
  @override
  Set<String> get transportHeaders => {
    'date',
    'content-length',
    'transfer-encoding',
    'x-frame-options',
    'x-content-type-options',
    'x-xss-protection',
    'x-powered-by',
  };

  @override
  Future<void> start(App<Object?, Object?> app) async {
    _server = await frog.serve(
      handler.use(cadenceProvider(() => Pass(app), afterResponse: queue)),
      InternetAddress.loopbackIPv4,
      0,
    );
  }

  @override
  Future<RawResponse> send(RawRequest request) async {
    final server = _server!;
    final uri = Uri.parse('http://${server.address.host}:${server.port}${request.uri}');
    final outgoing = await _client.openUrl(request.method.value, uri);
    outgoing
      ..followRedirects = false
      ..headers.removeAll('accept-encoding');
    for (final MapEntry(:key, :value) in request.headers.entries) {
      outgoing.headers
        ..noFolding(key)
        ..add(key, value, preserveHeaderCase: true);
    }
    await outgoing.addStream(request.body.read());
    final incoming = await outgoing.close();
    var headers = const Headers.empty();
    String? contentType;
    String? contentEncoding;
    incoming.headers.forEach((name, values) {
      for (final value in values) {
        switch (name) {
          case 'content-type':
            contentType = value;
          case 'content-encoding':
            contentEncoding = value;
          // The `serve` of dart_frog writes the values of a repeated header on one line, except `Set-Cookie`. For
          // a list header, HTTP makes the two forms equal (RFC 9110, section 5.3). Thus split the line again.
          case 'vary':
            for (final part in value.split(',')) {
              headers = headers.add(name, part.trim());
            }
          default:
            headers = headers.add(name, value);
        }
      }
    });
    final bytes = [for (final chunk in await incoming.toList()) ...chunk];
    // The `serve` of dart_frog keeps the default `Content-Type` of `dart:io` on a response with no body.
    if (bytes.isEmpty && contentType == 'text/plain; charset=utf-8') contentType = null;
    return RawResponse(
      status: incoming.statusCode,
      headers: headers,
      body: EncodedBody.bytes(bytes, contentType: contentType, contentEncoding: contentEncoding),
    );
  }

  @override
  Future<void> stop() async {
    _client.close(force: true);
    await _server?.close(force: true);
    await queue.drain();
  }
}

/// Mode B: `cadenceApp` serves each route of the app.
final class DartFrogModeB extends DartFrogAdapter {
  @override
  frog.Handler get handler => cadenceApp;
}

/// Mode A: one file route for each path of the showcase, as the routes of dart_frog give them.
///
/// Each file route sends its requests to the routes of its path with `cadenceFrog`. A path also has a file route
/// under `/v1` and `/v2`, for the version in the path. The last file route, `[...path].dart`, has no routes. Thus
/// the engine gives the `404` of a path that no route has.
final class DartFrogModeA extends DartFrogAdapter {
  @override
  frog.Handler get handler {
    final router = frog.Router();
    final byPath = <String, Map<frog.HttpMethod, List<Route<Object?, Object?>>>>{};
    for (final route in showcaseRoutes) {
      final method = frog.HttpMethod.values.firstWhere((method) => method.value == route.endpoint.method.value);
      ((byPath[route.endpoint.path] ??= {})[method] ??= []).add(route);
    }
    for (final MapEntry(key: path, value: routes) in byPath.entries) {
      final names = [
        for (final part in path.split('/'))
          if (part.startsWith(':')) part.substring(1),
      ];
      final pattern = path.replaceAllMapped(RegExp(r':(\w+)'), (match) => '<${match[1]}>');
      for (final prefix in ['', '/v1', '/v2']) {
        router.all('$prefix$pattern', _fileRoute(routes, names));
      }
    }
    router.all('/<path|.*>', (frog.RequestContext context, String _) => cadenceFrog(context, routes: const {}));
    return router.call;
  }

  /// Gives the `onRequest` of a file route with the path parameters [names]. dart_frog gives the value of each
  /// parameter as an argument.
  // A route of dart_frog has a different parameter list for each path.
  // ignore: prefer-explicit-function-type
  static Function _fileRoute(Map<frog.HttpMethod, List<Route<Object?, Object?>>> routes, List<String> names) =>
      switch (names) {
        [] => (frog.RequestContext context) => cadenceFrog(context, routes: routes),
        [final name] => (frog.RequestContext context, String value) => cadenceFrog(
          context,
          routes: routes,
          pathParameters: {name: value},
        ),
        _ => throw UnsupportedError('The showcase has no path with two parameters.'),
      };
}
