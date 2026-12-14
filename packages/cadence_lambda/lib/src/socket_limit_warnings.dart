/// The limits of an API Gateway WebSocket API.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The largest message, in bytes, that an API Gateway WebSocket API carries: 128 KB.
const apiGatewayMessageBytes = 128 * 1024;

/// The longest time with no message before an API Gateway WebSocket API closes a socket: 10 minutes.
const apiGatewayIdle = Duration(minutes: 10);

/// Gives a warning for each socket limit of [app] that API Gateway does not allow.
///
/// - If `RequestLimits.sockets.messageBytes` is larger than [apiGatewayMessageBytes], API Gateway refuses the
///   message before the app can give `PayloadTooLarge`.
/// - If `RequestLimits.sockets.idle` is longer than [apiGatewayIdle], API Gateway closes the socket first.
///
/// An app with no socket endpoint gets no warning. Each warning is `Inconsistent` with the rule `api_gateway_socket`.
/// `App.build` does not give these warnings, because the limits are correct on a server.
List<Issue> socketLimitWarnings(App<Object?, Object?> app) {
  final startup = StartupIssues();
  if (!app.routes.any((route) => route.endpoint.isSocket)) return startup.warnings;
  final limits = app.security.limits.sockets;
  if (limits.messageBytes > apiGatewayMessageBytes) {
    _warn(
      startup,
      'messageBytes',
      'A socket accepts a message of ${limits.messageBytes} bytes, but API Gateway '
          'carries $apiGatewayMessageBytes bytes at most. Set SocketLimits.messageBytes to that or less.',
    );
  }
  if (limits.idle > apiGatewayIdle) {
    _warn(
      startup,
      'idle',
      'A socket stays open for ${limits.idle.inMinutes} minutes with no message, but API '
          'Gateway closes it after ${apiGatewayIdle.inMinutes} minutes. Set SocketLimits.idle to that or less.',
    );
  }
  return startup.warnings;
}

void _warn(StartupIssues startup, String field, String reason) => startup.setting(
  'security',
  Inconsistent(['sockets.$field'], 'api_gateway_socket'),
  reason,
  severity: .warning,
);
