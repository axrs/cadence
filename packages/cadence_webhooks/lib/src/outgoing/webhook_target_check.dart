part of 'outgoing_webhooks.dart';

/// Gives `true` if the [address] is a public address: not private, loopback, link-local, multicast or unspecified.
bool isPublicAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal || address.isMulticast) return false;
  final bytes = address.rawAddress;
  if (address.type == .IPv4) {
    final [a, b, ..._] = bytes;
    return !(a == 0 ||
        a == 10 ||
        (a == 100 && b >= 64 && b < 128) ||
        (a == 172 && b >= 16 && b < 32) ||
        (a == 192 && b == 168) ||
        (a == 169 && b == 254));
  }
  // An IPv6 address: the unique local addresses fc00::/7, the unspecified address, and IPv4 in IPv6 (::ffff:0:0/96).
  final [top, ..._] = bytes;
  if ((top & 0xfe) == 0xfc || bytes.every((byte) => byte == 0)) return false;
  if (bytes case [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, ...final ipv4]) {
    return isPublicAddress(InternetAddress.fromRawAddress(Uint8List.fromList(ipv4)));
  }
  return true;
}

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

/// Sends a webhook with an `HttpClient` that does not follow a redirect. This function does not throw.
///
/// If the request cannot reach the target, gives a `Fail`.
Future<Checked<int>> httpWebhookPost(
  Uri url,
  Map<String, String> headers,
  List<int> body, {
  required Duration timeout,
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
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
