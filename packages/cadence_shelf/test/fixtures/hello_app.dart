/// A small app for the tests of `serveShelf`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// Answers `204` to `GET /hello`.
final class HelloHandler extends ActionHandler<Object?> {
  HelloHandler(Object? _);

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => const Reply.noContent();
}

Checked<Object?> readNothing(RequestReader r) => r.build(() => null);

const helloRoute = Route<Object?, Object?>.of(
  Endpoint<Object?>(
    name: 'Hello',
    method: HttpMethod.get,
    path: '/hello',
    incoming: RequestContract<Object?>(name: 'IncomingHello', read: readNothing),
    authentication: Authentication.none,
    responses: {},
  ),
  HelloHandler.new,
);

/// Builds the hello app. If [broken], the build fails with three issues.
Future<Checked<App<Object?, Object?>>> buildHello({bool broken = false}) async => App.build<Object?, Object?>(
  routes: [
    helloRoute,
    if (broken) helloRoute,
    if (broken)
      const Route<Object?, Object?>.of(
        Endpoint<Object?>(
          name: 'Secret',
          method: HttpMethod.get,
          path: '/secret',
          incoming: RequestContract<Object?>(name: 'IncomingSecret', read: readNothing),
          authentication: Authentication.required,
          responses: {},
        ),
        HelloHandler.new,
      ),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'a test app'),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
);
