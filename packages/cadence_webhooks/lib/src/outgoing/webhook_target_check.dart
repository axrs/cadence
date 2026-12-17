part of 'outgoing_webhooks.dart';

/// Gives `true` if the [address] is a public address: not private, loopback, link-local, multicast, reserved or
/// unspecified.
///
/// An IPv6 address that contains an IPv4 address is public only if its IPv4 address is public. These forms are
/// IPv4-mapped `::ffff:0:0/96`, IPv4-compatible `::/96`, NAT64 `64:ff9b::/96` and 6to4 `2002::/16`.
bool isPublicAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal || address.isMulticast) return false;
  final bytes = address.rawAddress;
  if (address.type == .IPv4) return _isPublicIpv4(bytes);
  final [top, ..._] = bytes;
  // The unique local addresses fc00::/7 and the unspecified address.
  if ((top & 0xfe) == 0xfc || bytes.every((byte) => byte == 0)) return false;
  return switch (_ipv4In(bytes)) {
    final ipv4? => isPublicAddress(InternetAddress.fromRawAddress(Uint8List.fromList(ipv4))),
    null => true,
  };
}

/// Gives `true` if the four [bytes] are a public IPv4 address.
bool _isPublicIpv4(List<int> bytes) {
  final [a, b, c, ..._] = bytes;
  return !(a == 0 ||
      a == 10 ||
      a == 127 ||
      a >= 224 ||
      (a == 100 && b >= 64 && b < 128) ||
      (a == 172 && b >= 16 && b < 32) ||
      (a == 192 && b == 168) ||
      (a == 192 && b == 0 && c == 0) ||
      (a == 198 && (b == 18 || b == 19)) ||
      (a == 169 && b == 254));
}

/// Gives the IPv4 address in the 16 [bytes] of an IPv6 address, or `null` if the address has no IPv4 address.
List<int>? _ipv4In(List<int> bytes) => switch (bytes) {
  [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, ...final ipv4] => ipv4,
  [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, ...final ipv4] => ipv4,
  [0, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0, ...final ipv4] => ipv4,
  [0x20, 0x02, final a, final b, final c, final d, ...] => [a, b, c, d],
  _ => null,
};

/// Gives the addresses of the [host] from the system. This function does not throw.
///
/// If the lookup fails, gives a `Fail`.
Future<Checked<List<InternetAddress>>> lookUpHost(String host) async {
  try {
    return Pass(await InternetAddress.lookup(host));
  } on Object catch (error) {
    return Fail(Issues.single(UpstreamFailed('dns', cause: error)));
  }
}

/// Sends a webhook with an `HttpClient` that does not follow a redirect, only to a public address.
///
/// The client looks up the host one time, and connects to the address that it checked. Thus a second answer of
/// the DNS cannot send the request to a private address. TLS still checks the certificate against the host name. If
/// an address of the host is not public, gives a `Fail`. This function does not throw.
Future<Checked<int>> publicWebhookPost(
  Uri url,
  Map<String, String> headers,
  List<int> body, {
  required Duration timeout,
}) => _post(HttpClient()..connectionFactory = _publicConnection, (url: url, headers: headers, body: body), timeout);

/// Connects to the first address of the host of [uri], if each address of the host is public.
Future<ConnectionTask<Socket>> _publicConnection(Uri uri, String? proxyHost, int? proxyPort) async {
  final addresses = await InternetAddress.lookup(uri.host);
  if (addresses.isEmpty || !addresses.every(isPublicAddress)) {
    throw SocketException('The host ${uri.host} is not a public address.');
  }
  // A looked-up address keeps the host name. The TLS check of the certificate uses that name.
  final [address, ..._] = addresses;
  return uri.scheme == 'https' ? SecureSocket.startConnect(address, uri.port) : Socket.startConnect(address, uri.port);
}

/// Sends a webhook with an `HttpClient` that does not follow a redirect. This function does not throw.
///
/// The client can connect to each address. Use it only if the app allows private addresses. If the request cannot
/// reach the target, gives a `Fail`.
Future<Checked<int>> httpWebhookPost(
  Uri url,
  Map<String, String> headers,
  List<int> body, {
  required Duration timeout,
}) => _post(HttpClient(), (url: url, headers: headers, body: body), timeout);

/// Sends the [message] with the [client], and closes the client.
Future<Checked<int>> _post(
  HttpClient client,
  ({Uri url, Map<String, String> headers, List<int> body}) message,
  Duration timeout,
) async {
  final (url, headers, body) = (message.url, message.headers, message.body);
  client.connectionTimeout = timeout;
  try {
    final request = await client.postUrl(url).timeout(timeout);
    request.followRedirects = false;
    headers.forEach(request.headers.set);
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close().timeout(timeout);
    // Read the body, so that the connection closes. The status is the only result.
    await response.drain<void>().timeout(timeout);
    return Pass(response.statusCode);
  } on TimeoutException {
    return Fail(Issues.single(const UpstreamTimedOut('webhook')));
  } on Object catch (error) {
    return Fail(Issues.single(UpstreamFailed('webhook', cause: error)));
  } finally {
    client.close(force: true);
  }
}

/// The result of one request to the target of a subscription.
sealed class _SendResult {
  const _SendResult();
}

/// The target answered with the [status].
final class _Answered extends _SendResult {
  const _Answered(this.status);

  final int status;
}

/// The request was not sent, or the target did not answer. The [reason] tells why.
final class _NotSent extends _SendResult {
  const _NotSent(this.reason);

  final String reason;
}
