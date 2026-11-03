// A test starts this program. The file is not a test.
// ignore_for_file: prefer-correct-test-file-name
/// A worker that answers each request with its pid and the client that it sees, for the tests of the proxy.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_server/cadence_server.dart';

/// Answers each request with `<pid> <client IP> <client port>`.
final class Echo implements Interceptor<Object?> {
  const Echo();

  @override
  Future<RawResponse> intercept(Exchange<Object?> exchange, Next<Object?> next) async {
    final meta = exchange.request.meta;
    final port = (meta.raw! as HttpRequest).connectionInfo!.remotePort;
    return RawResponse(
      status: 200,
      body: EncodedBody.bytes(utf8.encode('$pid ${meta.clientIp} $port'), contentType: 'text/plain'),
    );
  }
}

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

Future<Checked<App<Object?, Object?>>> buildEcho() async => App.build<Object?, Object?>(
  routes: [
    Route.of(
      const Endpoint<Object?>(
        name: 'WhoAmI',
        method: HttpMethod.get,
        path: '/whoami',
        incoming: RequestContract<Object?>(name: 'IncomingWhoAmI', read: _readNothing),
        authentication: .none,
        responses: {},
      ),
      (_) => throw StateError('The echo interceptor answers each request.'),
    ),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'a test of the proxy'),
  interceptors: const [Echo()],
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
);

Future<void> main() =>
    serveCadence<Object?, Object?>(buildEcho, host: InternetAddress.loopbackIPv4, port: 0, workers: 2);
