/// The address that a server binds, and the URI of a server.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'tracked_server_socket.dart';

/// Gives the address that a server binds for [host]. Each server of cadence uses this function before the bind.
///
/// - The text `localhost` gives the IPv4 loopback address, `127.0.0.1`.
/// - An `InternetAddress` stays the same.
/// - Other text is an address, or a name that the function looks up. The result is the first address of the name.
///
/// If the name does not resolve, the result is a `Fail` with `Unavailable`. If [host] is not a `String` or an
/// `InternetAddress`, the result is also a `Fail` with `Unavailable`. This function does not throw.
Future<Checked<InternetAddress>> bindAddress(Object host) async {
  switch (host) {
    case final InternetAddress address:
      return Pass(address);
    case 'localhost':
      return Pass(InternetAddress.loopbackIPv4);
    case final String text:
      if (InternetAddress.tryParse(text) case final address?) return Pass(address);
      return _lookUp(text);
  }
  return Fail(
    Issues.single(const Unavailable(), hint: Because('The host $host is not a String or an InternetAddress.')),
  );
}

/// Opens a server socket on [port] and on the address that [bindAddress] gives for [host].
///
/// If [shared] is `true`, more isolates of this process can open the same port. If the name does not resolve or the
/// port does not open, the result is a `Fail` with `Unavailable`. The hint gives the reason. This function does not
/// throw.
Future<Checked<ServerSocket>> bindServer(Object host, int port, {bool shared = false}) async {
  switch (await bindAddress(host)) {
    case Fail(:final issues):
      return Fail(issues);
    case Pass(value: final address):
      try {
        return Pass(await ServerSocket.bind(address, port, shared: shared));
      } on Object catch (error) {
        return Fail(Issues.single(const Unavailable(), hint: Because('The port does not open ($error).')));
      }
  }
}

/// Opens the [port] on the address of [host]. If [adminPort] is not `null`, also opens the admin port on that address.
///
/// The result has the server socket of each port, in a `TrackedServerSocket`. If a port does not open, the function
/// writes the reason to [err], closes the other port, and gives a `Fail` with `Unavailable`. This function does
/// not throw.
Future<Checked<(TrackedServerSocket, TrackedServerSocket?)>> bindPorts(
  Object host, {
  required int port,
  required int? adminPort,
  required StringSink err,
}) async {
  final ServerSocket main;
  switch (await bindServer(host, port)) {
    case Fail(:final issues):
      err.writeln('The server did not open $host:$port: ${issues.map((issue) => issue.describe()).join(' ')}');
      return Fail(issues);
    case Pass(:final value):
      main = value;
  }
  if (adminPort == null) return Pass((TrackedServerSocket(main), null));
  switch (await bindServer(main.address, adminPort)) {
    case Fail(:final issues):
      await main.close();
      err.writeln(
        'The admin server did not open $host:$adminPort: ${issues.map((issue) => issue.describe()).join(' ')}',
      );
      return Fail(issues);
    case Pass(:final value):
      return Pass((TrackedServerSocket(main), TrackedServerSocket(value)));
  }
}

/// The URI of a server that listens on [address] and [port], for example `http://127.0.0.1:8080`.
///
/// The host of the URI is the bound address as text, not a name.
Uri serverUri(InternetAddress address, int port) => .new(scheme: 'http', host: address.address, port: port);

Future<Checked<InternetAddress>> _lookUp(String name) async {
  try {
    final found = await InternetAddress.lookup(name);
    if (found.isNotEmpty) return Pass(found.first);
    return Fail(Issues.single(const Unavailable(), hint: Because('The name $name has no address.')));
  } on Object catch (error) {
    return Fail(Issues.single(const Unavailable(), hint: Because('The name $name does not resolve ($error).')));
  }
}
