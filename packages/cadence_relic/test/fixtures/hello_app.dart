/// A small app for the tests of `serveRelic`.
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
    authentication: .none,
    responses: {},
  ),
  HelloHandler.new,
);

/// Answers `204` to `POST /small`. A body of more than 8 bytes gets a `413`.
const smallRoute = Route<Object?, Object?>.of(
  Endpoint<Object?>(
    name: 'Small',
    method: HttpMethod.post,
    path: '/small',
    incoming: RequestContract<Object?>(name: 'IncomingSmall', read: readNothing, body: .optional),
    authentication: .none,
    idempotency: Idempotency.notApplicable(reason: 'a test route'),
    maxBodyBytes: 8,
    responses: {},
  ),
  HelloHandler.new,
);

/// An authenticator that trusts the claims of a gateway, as `GatewayClaimsAuthenticator` of Lambda does.
final class TrustingAuthenticator implements Authenticator<Object?>, TrustsGateway {
  const TrustingAuthenticator();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, Object? dependencies) async => const Anonymous();
}

/// Builds the hello app. If [broken], the build fails with three issues. If [admin], the app has the open admin
/// route `GET /_admin/ping`. If [gateway], the app has a [TrustingAuthenticator].
Future<Checked<App<Object?, Object?>>> buildHello({
  bool broken = false,
  bool admin = false,
  bool versioned = false,
  bool gateway = false,
}) async => App.build<Object?, Object?>(
  routes: [
    helloRoute,
    smallRoute,
    if (admin) ...adminRoutes<Object?>(open: {.ping}),
    if (broken) helloRoute,
    if (broken)
      const Route<Object?, Object?>.of(
        Endpoint<Object?>(
          name: 'Secret',
          method: HttpMethod.get,
          path: '/secret',
          incoming: RequestContract<Object?>(name: 'IncomingSecret', read: readNothing),
          authentication: .required,
          responses: {},
        ),
        HelloHandler.new,
      ),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'a test app'),
  versions: versioned
      ? VersionPolicy(
          scheme: .major,
          versions: [VersionInfo(const ApiVersion.major(1), released: DateTime.utc(2026))],
        )
      : const VersionPolicy.single(),
  authenticator: gateway ? const TrustingAuthenticator() : const NoAuthenticator<Object?>(),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
);
