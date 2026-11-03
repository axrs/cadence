/// The strategy that decides the IP address of the client of a request, for each server adapter.
library;

import 'dart:io';

/// Decides the IP address of the client of a [ConnectionView], and whether the client used HTTPS.
///
/// Behind a load balancer or a proxy, the address of the socket is the address of the proxy. A proxy adds the
/// address of its peer to the `Forwarded` header or the `X-Forwarded-For` header. A client can also write these
/// headers, so only the hops that you trust tell the truth.
///
/// A proxy that ends TLS also tells the protocol of its peer: `proto` in `Forwarded`, or `X-Forwarded-Proto`. The
/// same trusted hops decide the protocol.
///
/// The default is [ClientIp.socket], which trusts no header.
sealed class ClientIp {
  const ClientIp();

  /// Uses the address of the socket. Use this strategy only if there is no proxy in front of the server.
  const factory ClientIp.socket() = _Socket;

  /// Reads the forwarded addresses from the right, and skips the [trustedHops] proxies in front of the server.
  ///
  /// The chain of addresses is the forwarded addresses, from left to right, and then the address of the socket.
  /// The client is the address that is [trustedHops] places to the left of the socket. If the chain is shorter,
  /// the client is the first address of the chain.
  ///
  /// The `Forwarded` header (RFC 7239) has priority. If it is not there, the strategy reads `X-Forwarded-For`.
  /// If [trustedHops] is `0`, the strategy is the same as [ClientIp.socket].
  ///
  /// The protocol comes from the same proxy as the client address: the proxy that is farthest from the server and
  /// that you trust. The `proto` of `Forwarded` has priority. If `Forwarded` is not there, the strategy reads
  /// `X-Forwarded-Proto`.
  ///
  /// Warning: Set [trustedHops] to the number of proxies that you control. If the number is too large, a client
  /// can choose its own address and its own protocol.
  const factory ClientIp.fromForwarded({required int trustedHops}) = _Forwarded;

  /// Gives the IP address of the client of [request], or `null` if the strategy cannot find a valid address.
  ///
  /// The address has no port and no brackets, for example `203.0.113.7` or `2001:db8::1`. This method does not
  /// throw.
  String? addressOf(ConnectionView request);

  /// Whether the client sent [request] with HTTPS.
  ///
  /// If the URI of [request] has the scheme `https`, the result is `true`. Otherwise, the strategy reads the
  /// forwarded protocol, if it trusts a proxy. This method does not throw.
  bool httpsOf(ConnectionView request) => request.requestedUri.scheme == 'https';

  /// The URI of [request], with the scheme `https` if [httpsOf] is `true`.
  ///
  /// If the URI has the scheme `http` and the port 80, the new URI has the default port of HTTPS.
  Uri uriFrom(ConnectionView request) {
    final uri = request.requestedUri;
    if (uri.scheme != 'http' || !httpsOf(request)) return uri;
    return uri.replace(scheme: 'https', port: uri.port == 80 ? 443 : uri.port);
  }

  /// The text of the strategy, for example `ClientIp.socket()`. Each subclass gives it.
  @override
  // The declaration tells DCM that each subclass gives a text. It is not a new implementation.
  // ignore: avoid-unnecessary-overrides
  String toString();
}

/// Gives the URI of a request that a `dart:io` server got, with no part from a forwarded header.
///
/// `HttpRequest.requestedUri` of `dart:io` takes the scheme from `X-Forwarded-Proto` and the host from
/// `X-Forwarded-Host`, if the request has them. A client can send these headers. Thus:
///
/// - If [headers] has `X-Forwarded-Proto`, the scheme comes from [secure], which tells if the connection uses TLS.
/// - If [headers] has `X-Forwarded-Host`, the host and the port come from the `Host` header.
///
/// Otherwise the part of [requestedUri] stays. Then only a hop that [ClientIp] trusts can change the scheme.
Uri connectionUri(Uri requestedUri, Map<String, List<String>> headers, {bool secure = false}) {
  var uri = requestedUri;
  if (headers.containsKey('x-forwarded-proto')) uri = uri.replace(scheme: secure ? 'https' : 'http');
  if (headers.containsKey('x-forwarded-host')) {
    final host = headers['host']?.firstOrNull?.trim();
    final parsed = host == null || host.isEmpty ? null : Uri.tryParse('${uri.scheme}://$host');
    if (parsed != null && parsed.host.isNotEmpty) uri = uri.replace(host: parsed.host, port: parsed.port);
  }
  return uri;
}

/// What [ClientIp] reads of a request. Each adapter makes it from the request of its server.
final class ConnectionView {
  /// Makes the view of a request.
  const ConnectionView({required this.requestedUri, this.headers = const {}, this.socketAddress});

  /// The URI that the client asked for, with the scheme and the host that the server saw.
  final Uri requestedUri;

  /// Each value of each header, with the lowercase name as the key.
  final Map<String, List<String>> headers;

  /// The address of the socket of the client, or `null` if the server does not know it.
  final String? socketAddress;
}

final class _Socket extends ClientIp {
  const _Socket();

  @override
  String? addressOf(ConnectionView request) => _socketOf(request);

  @override
  String toString() => 'ClientIp.socket()';
}

final class _Forwarded extends ClientIp {
  const _Forwarded({required this.trustedHops}) : assert(trustedHops >= 0, 'trustedHops must not be negative');

  final int trustedHops;

  @override
  String? addressOf(ConnectionView request) {
    final chain = [..._forwardedOf(request), _socketOf(request)];
    final index = chain.length - 1 - trustedHops;
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    return _address(chain[index < 0 ? 0 : index]);
  }

  @override
  bool httpsOf(ConnectionView request) {
    if (super.httpsOf(request)) return true;
    if (trustedHops == 0) return false;
    final protocols = _protocolsOf(request);
    if (protocols.isEmpty) return false;
    final index = protocols.length - trustedHops;
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    return protocols[index < 0 ? 0 : index]?.toLowerCase() == 'https';
  }

  @override
  String toString() => 'ClientIp.fromForwarded(trustedHops: $trustedHops)';
}

/// The address of the socket of [request], or `null` if shelf does not give it.
String? _socketOf(ConnectionView request) => request.socketAddress;

/// The forwarded addresses of [request], from left to right. A value that is not an address stays in the list,
/// so that it keeps its place in the chain.
List<String?> _forwardedOf(ConnectionView request) {
  if (request.headers['forwarded'] case final values? when values.isNotEmpty) {
    return [
      for (final element in values.expand((value) => value.split(','))) _forParameter(element),
    ];
  }
  return [
    for (final value in request.headers['x-forwarded-for'] ?? const <String>[])
      for (final item in value.split(',')) item.trim(),
  ];
}

/// The forwarded protocols of [request], from left to right. Each proxy adds one. An element of `Forwarded` with no
/// `proto` stays in the list as `null`, so that it keeps its place in the chain.
List<String?> _protocolsOf(ConnectionView request) {
  if (request.headers['forwarded'] case final values? when values.isNotEmpty) {
    return [
      for (final element in values.expand((value) => value.split(','))) _parameter(element, 'proto'),
    ];
  }
  return [
    for (final value in request.headers['x-forwarded-proto'] ?? const <String>[])
      for (final item in value.split(',')) item.trim(),
  ];
}

/// The value of the `for` parameter of one element of a `Forwarded` header, or `null`.
String? _forParameter(String element) => _parameter(element, 'for');

/// The value of the parameter [name] of one element of a `Forwarded` header, or `null`.
String? _parameter(String element, String name) {
  for (final pair in element.split(';')) {
    final index = pair.indexOf('=');
    if (index < 0 || pair.substring(0, index).trim().toLowerCase() != name) continue;
    final value = pair.substring(index + 1).trim();
    return value.length >= 2 && value.startsWith('"') && value.endsWith('"')
        ? value.substring(1, value.length - 1)
        : value;
  }
  return null;
}

/// The IP address in [value], without a port and without brackets, or `null` if [value] is not an IP address.
String? _address(String? value) {
  if (value == null) return null;
  final text = switch (value) {
    // An IPv6 address in brackets, maybe with a port: `[2001:db8::1]:4711`.
    _ when value.startsWith('[') && value.contains(']') => value.substring(1, value.indexOf(']')),
    // An IPv4 address with a port: `203.0.113.7:4711`.
    _ when ':'.allMatches(value).length == 1 => value.substring(0, value.indexOf(':')),
    _ => value,
  };
  return InternetAddress.tryParse(text)?.address;
}
