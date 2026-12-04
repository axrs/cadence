/// The checks of the rate limits for one request.
library;

import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';

import '../handler/request_context.dart';
import '../http/raw_request.dart';
import 'rate_limit_store.dart';
import 'rate_limits.dart';

/// Whether the engine checks [limit] in the first `is_rate_limited` node, before the interceptors and the
/// authentication.
///
/// A limit by the client address, with no size hook, is early. A `concurrent` limit by endpoint is also early. Thus a
/// request waits for its slot before the unit of work begins. The engine checks each other limit in the second node,
/// after it parses the request. That node has the identity, the context and the body.
///
/// A limit by API key id is not early. The id of a key that is not verified is only a claim of the caller. If the
/// engine counted it, an anonymous caller could use the limit of the owner of the key.
bool checksEarly(RateLimit limit) => switch (limit) {
  WindowLimit(:final key, sizedBy: null) || ConcurrentLimit(:final key) => key == .ip || key == .endpoint,
  WindowLimit() || ExemptLimit() => false,
};

/// Gives the check of each limit in [limits] for one request, with the limit. A `concurrent` limit has no check of
/// the store, so the result does not have it. See [concurrentBuckets].
///
/// The [parts] and the [ctx] are necessary for a limit that is not early. If a limit has no value for its key, for
/// example a request with no tenant, the limit does not count the request.
///
/// A request with no client address is the exception. Its limits by address share one counter, `ip:unknown`. A
/// client that hides its address thus shares one limit with each client that hides its address.
///
/// A limit by address counts an IPv6 client by its `/64` prefix. One client usually has a `/64` network, and can send
/// each request from a different address in it. An IPv4 address mapped to IPv6 counts as the IPv4 address.
///
/// A default limit of [app] uses one counter for all endpoints. A limit of the endpoint uses a counter for the
/// endpoint only. For an anonymous caller, a limit by subject counts by the client address. A limit by API key id
/// counts only a caller that an API key authenticated.
List<(WindowLimit, RateLimitCheck)> rateLimitChecks(
  Iterable<RateLimit> limits, {
  required RateLimits app,
  required Endpoint<Object?> endpoint,
  required RawRequest request,
  RequestParts? parts,
  RequestContext? ctx,
}) => [
  for (final (limit, bucket) in _buckets(
    limits.whereType<WindowLimit>(),
    (app: app, endpoint: endpoint, request: request, parts: parts, ctx: ctx),
  ))
    (
      limit,
      RateLimitCheck.of(
        limit,
        bucket: bucket,
        size: switch (limit.sizedBy) {
          null => null,
          final hook => _hook<SizeHook>(app, hook.name).read(ctx!),
        },
      ),
    ),
];

/// Gives the counter of each `concurrent` limit in [limits] for one request, with the limit.
///
/// The keys are the same as in [rateLimitChecks]. A limit by endpoint counts each endpoint separately, also a
/// default limit of [app].
List<(ConcurrentLimit, String)> concurrentBuckets(
  Iterable<RateLimit> limits, {
  required RateLimits app,
  required Endpoint<Object?> endpoint,
  required RawRequest request,
  RequestContext? ctx,
}) => _buckets(
  limits.whereType<ConcurrentLimit>(),
  (app: app, endpoint: endpoint, request: request, parts: null, ctx: ctx),
).toList();

/// The values of one request that the keys of its limits read. A limit that is not early also reads the `parts` and
/// the context.
typedef _Scope = ({
  RateLimits app,
  Endpoint<Object?> endpoint,
  RawRequest request,
  RequestParts? parts,
  RequestContext? ctx,
});

/// Gives the counter of each limit in [limits] that has a value for its key in the [scope].
Iterable<(L, String)> _buckets<L extends RateLimit>(Iterable<L> limits, _Scope scope) sync* {
  final (:app, :endpoint, :request, parts: _, ctx: _) = scope;
  for (final limit in limits) {
    final value = _valueOf(limit, scope, ip: 'ip:${addressKey(request.meta.clientIp)}');
    final name = switch (limit) {
      WindowLimit(:final name) || ConcurrentLimit(:final name) => name,
      ExemptLimit() => null,
    };
    if (value == null || name == null) continue;
    final shared = app.defaults.any((shared) => identical(shared, limit));
    yield (limit, shared ? '$name|$value' : '${endpoint.name}|$name|$value');
  }
}

/// Gives the value of the key of the [limit] in the [scope], or `null` if the request has no value for the key.
///
/// The [ip] is the key of the client address. An exemption has no key.
String? _valueOf(RateLimit limit, _Scope scope, {required String ip}) {
  final (:app, :endpoint, :request, :parts, :ctx) = scope;
  String? as(String prefix, String? value) => value == null ? null : '$prefix:$value';
  return switch (limit) {
    WindowLimit(key: .request, :final read?) => as('req', read(parts!)),
    WindowLimit(key: .context, :final hook?) => as('ctx', _hook<KeyHook>(app, hook.name).read(ctx!)),
    WindowLimit(:final key) || ConcurrentLimit(:final key) => switch (key) {
      .ip => ip,
      .apiKeyId => ctx!.identity?.kind == .apiKey ? as('key', app.apiKeyIdOf?.call(request)) : null,
      .subject => as('sub', ctx!.identity?.subject) ?? ip,
      .tenant => as('tenant', ctx!.identity?.tenant),
      .endpoint => 'endpoint:${endpoint.name}',
      .request || .context => null,
    },
    ExemptLimit() => null,
  };
}

/// Gives the part of the client address [ip] that a limit by address counts.
///
/// * `null` gives `unknown`.
/// * An IPv6 address gives its `/64` prefix in canonical form, for example `2001:db8:0:1::/64`.
/// * An IPv4 address mapped to IPv6, for example `::ffff:192.0.2.1`, gives the IPv4 address.
/// * Another value, for example an IPv4 address, does not change.
String addressKey(String? ip) {
  if (ip == null) return 'unknown';
  if (!ip.contains(':')) return ip;
  var text = ip.startsWith('[') && ip.endsWith(']') ? ip.substring(1, ip.length - 1) : ip;
  final zone = text.indexOf('%');
  if (zone >= 0) text = text.substring(0, zone);
  final List<int> bytes;
  try {
    bytes = Uri.parseIPv6Address(text);
  } on FormatException {
    return ip;
  }
  if (bytes case [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, ...final ipv4]) return ipv4.join('.');
  final view = ByteData.sublistView(Uint8List.fromList(bytes));
  final groups = [for (var i = 0; i < 8; i += 2) view.getUint16(i).toRadixString(16)];
  // Remove the zero groups at the end, as the canonical form (RFC 5952) does with `::`.
  while (groups.isNotEmpty && groups.last == '0') {
    groups.removeLast();
  }
  return '${groups.join(':')}::/64';
}

/// Gives the hook of the [app] with the [name] as an [H].
///
/// `App.build` makes sure that each hook that a limit names is in the app and is of the correct kind. Thus the cast
/// is correct.
H _hook<H extends RateLimitHook>(RateLimits app, String name) => app.hooks[name]! as H;
