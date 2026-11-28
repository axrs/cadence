/// Mode B of dart_frog: one catch-all route sends each request to the cadence app.
library;

import 'package:cadence/cadence.dart' hide RequestContext;
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:dart_frog/dart_frog.dart';

import 'cadence_provider.dart';
import 'frog_server.dart';

/// The source of each request that this package makes.
const dartFrogSource = 'dart_frog';

/// Sends the request of [context] to the app that `cadenceProvider` built, and gives the response.
///
/// ```dart
/// // routes/[...path].dart
/// Future<Response> onRequest(RequestContext context, String _) => cadenceApp(context);
/// ```
///
/// The app does the routing. Thus it gives its own `404`, and its own `405` with `Allow`. The request has:
///
/// - The source `dart_frog`, and the dart_frog request in `meta.raw`.
/// - The address of the client that `ProvidedApp.clientIp` decides.
///
/// The after-response work of the request goes to `ProvidedApp.afterResponse`. It starts after the response.
///
/// Do not call this function from a route that `cadenceProvider` does not wrap. Then dart_frog has no
/// `ProvidedApp`, and `context.read` throws. The app itself does not throw.
Future<Response> cadenceApp(RequestContext context) {
  final provided = context.read<ProvidedApp>();
  return serveWith(provided.app, provided, context);
}

/// Sends the request of [context] to [app], with the settings of [provided] and the [pathParameters].
///
/// The request has the source `dart_frog`, and the dart_frog request in `meta.raw`. The after-response work goes
/// to `ProvidedApp.afterResponse`. The request goes on the path of `answerGuarded`. If `Host`, `X-Forwarded-Host` or
/// `X-Forwarded-Proto` can change the path of the request, the response is `400` with `Connection: close`, and [app]
/// does not get the request.
///
/// If the server comes from `CadenceHost.serve`, the response has the write time of [app]. Then the server closes
/// the connection of a client that does not read the response in this time. This function does not throw.
Future<Response> serveWith(
  App<Object?, Object?> app,
  ProvidedApp provided,
  RequestContext context, {
  Map<String, String> pathParameters = const {},
}) async {
  final frogRequest = context.request;
  return await fromShelfHandler((request) async {
    final (:response, :writeTimeout) = await answerGuarded(
      app,
      provided.afterResponse,
      headers: connectionViewOf(request).headers,
      body: request.read(),
      requestOf: (body) => _fromFrog(
        frogRequest,
        fromShelf(
          request.change(body: body),
          clientIp: provided.clientIp,
          pathParameters: pathParameters,
        ),
      ),
    );
    final shelfResponse = toShelfResponse(response);
    final guard = FrogConnections.guardOf(request.context, writeTimeout);
    return guard == null ? shelfResponse : shelfResponse.change(body: guard.stream(shelfResponse.read()));
  })(context);
}

/// Gives [raw] with the source `dart_frog`, and [frogRequest] in `meta.raw`.
RawRequest _fromFrog(Request frogRequest, RawRequest raw) {
  final meta = raw.meta;
  return raw.copyWith(
    meta: RequestMeta(
      requestId: meta.requestId,
      source: dartFrogSource,
      deadline: meta.deadline,
      traceId: meta.traceId,
      clientIp: meta.clientIp,
      raw: frogRequest,
      mountPath: meta.mountPath,
    ),
  );
}
