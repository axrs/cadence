/// The middleware that builds a cadence app one time and provides it to the routes of dart_frog.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:dart_frog/dart_frog.dart';

/// The app that [cadenceProvider] built, with no type arguments, and the settings of the adapters.
///
/// dart_frog finds a provided value by the name of its type. The adapters of this package do not know the root
/// type and the dependency type of the app. Thus they read this holder.
final class ProvidedApp {
  /// Makes the holder of [app].
  ///
  /// If you do not give [afterResponse], the holder makes a new queue.
  ProvidedApp(this.app, {AfterResponseQueue? afterResponse, this.clientIp = const ClientIp.socket()})
    : afterResponse = afterResponse ?? AfterResponseQueue();

  /// The built app.
  final App<Object?, Object?> app;

  /// The queue of the after-response work of the requests, for example the `afterCommit` effects.
  final AfterResponseQueue afterResponse;

  /// The strategy that decides the address of the client and whether the client used HTTPS.
  final ClientIp clientIp;
}

/// Gives a middleware that builds the app with [build] one time, and provides it to each request.
///
/// ```dart
/// // routes/_middleware.dart
/// Handler middleware(Handler handler) => handler.use(cadenceProvider(() => buildShopApp(localRoot())));
/// ```
///
/// The middleware calls [build] at the first request, and keeps the result. Each request reads the same app:
///
/// - `context.read<App<R, D>>()` gives the app with its types.
/// - `context.read<ProvidedApp>()` gives the app with no type arguments.
///
/// The adapters give the after-response work of each request to [afterResponse]. Give your own queue to wait for
/// the work when the server stops. The default is a new queue for this middleware. The [clientIp] strategy decides
/// the address of each client. The default trusts no header.
///
/// If [build] gives a `Fail` or throws, the server does not stop. Each request gets `503` with a problem that
/// shows no detail. The middleware calls [onFail] one time with the issues. The default [onFail] writes the issues
/// to the standard error.
Middleware cadenceProvider<R, D>(
  FutureOr<Checked<App<R, D>>> Function() build, {
  void Function(Issues issues)? onFail,
  AfterResponseQueue? afterResponse,
  ClientIp clientIp = const ClientIp.socket(),
}) {
  final queue = afterResponse ?? AfterResponseQueue();
  Future<Checked<App<R, D>>>? built;
  ProvidedApp? provided;
  return (handler) => (context) async {
    switch (await (built ??= _build(build, onFail ?? _writeIssues))) {
      case Pass(value: final app):
        final holder = provided ??= ProvidedApp(app, afterResponse: queue, clientIp: clientIp);
        return handler(context.provide<App<R, D>>(() => app).provide<ProvidedApp>(() => holder));
      case Fail():
        return _unavailable();
    }
  };
}

Future<Checked<App<R, D>>> _build<R, D>(
  FutureOr<Checked<App<R, D>>> Function() build,
  void Function(Issues issues) onFail,
) async {
  Checked<App<R, D>> result;
  try {
    result = await build();
  } on Object catch (error, stackTrace) {
    result = Fail(Issues.single(Unexpected(error, stackTrace)));
  }
  // Refuse an authenticator that trusts a gateway. dart_frog has no gateway that verifies the claims.
  if (result case Pass(value: final app)) {
    if (refuseGatewayTrust(app.authenticator, runtime: 'dart_frog') case Fail(:final issues)) {
      result = Fail<App<R, D>>(issues);
    }
  }
  if (result case Fail(:final issues)) onFail(issues);
  return result;
}

/// The `503` problem of a request when the app did not build. It shows no issue, because the issues can tell how
/// the service is made.
Response _unavailable() => Response(
  statusCode: 503,
  body: jsonEncode({'type': 'about:blank', 'title': 'Service Unavailable', 'status': 503}),
  headers: {'content-type': 'application/problem+json'},
);

void _writeIssues(Issues issues) {
  stderr.writeln('The cadence app did not build, so each request gets 503. Issues: ${issues.length}.');
  for (final issue in issues) {
    stderr.writeln(
      [
        '  - ${issue.code}',
        if (issue.at.pointer.isNotEmpty) ' at ${issue.at.pointer}',
        if (issue.hint case Because(:final reason)) ': $reason',
      ].join(),
    );
  }
}
