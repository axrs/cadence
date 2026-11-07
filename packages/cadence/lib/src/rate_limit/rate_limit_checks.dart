/// The checks of the rate limits for one request.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../handler/request_context.dart';
import '../http/raw_request.dart';
import 'rate_limit_store.dart';
import 'rate_limits.dart';

/// Whether the engine checks [limit] in the first `is_rate_limited` node, before the interceptors and the
/// authentication.
///
/// A limit by the client address, with no size hook, is early. The engine checks each other limit in the second node,
/// after it parses the request. That node has the identity, the context and the body.
///
/// A limit by API key id is not early. The id of a key that is not verified is only a claim of the caller. If the
/// engine counted it, an anonymous caller could use the limit of the owner of the key.
bool checksEarly(RateLimit limit) => limit.key == .ip && limit.sizedBy == null;

/// Gives the check of each limit in [limits] for one request, with the limit.
///
/// The [parts] and the [ctx] are necessary for a limit that is not early. If a limit has no value for its key, for
/// example a request with no tenant, the limit does not count the request.
///
/// A request with no client address is the exception. Its limits by address share one counter, `ip:unknown`. A
/// client that hides its address thus shares one limit with each client that hides its address.
///
/// A default limit of [app] uses one counter for all endpoints. A limit of the endpoint uses a counter for the
/// endpoint only. For an anonymous caller, a limit by subject counts by the client address. A limit by API key id
/// counts only a caller that an API key authenticated.
List<(RateLimit, RateLimitCheck)> rateLimitChecks(
  Iterable<RateLimit> limits, {
  required RateLimits app,
  required Endpoint<Object?> endpoint,
  required RawRequest request,
  RequestParts? parts,
  RequestContext? ctx,
}) {
  String? as(String prefix, String? value) => value == null ? null : '$prefix:$value';
  final ip = 'ip:${request.meta.clientIp ?? 'unknown'}';
  return [
    for (final limit in limits)
      if (switch (limit.key!) {
            .ip => ip,
            .apiKeyId => ctx!.identity?.kind == .apiKey ? as('key', app.apiKeyIdOf?.call(request)) : null,
            .request => as('req', limit.read!(parts!)),
            .subject => as('sub', ctx!.identity?.subject) ?? ip,
            .tenant => as('tenant', ctx!.identity?.tenant),
            .context => as('ctx', (app.hooks[limit.hook!.name]! as KeyHook).read(ctx!)),
          }
          case final value?)
        (
          limit,
          RateLimitCheck.of(
            limit,
            bucket: app.defaults.any((shared) => identical(shared, limit))
                ? '${limit.name ?? 'null'}|$value'
                : '${endpoint.name}|${limit.name ?? 'null'}|$value',
            size: switch (limit.sizedBy) {
              null => null,
              final hook => (app.hooks[hook.name]! as SizeHook).read(ctx!),
            },
          ),
        ),
  ];
}
