/// The guarded path of each request through an app, for each server adapter.
library;

import 'package:cadence/cadence.dart';

import 'client_ip.dart';
import 'guarded_body.dart';

/// The response that [answerGuarded] gives, and the longest time that one write of its body can wait for the
/// client. A `writeTimeout` of `null` has no limit.
typedef GuardedAnswer = ({RawResponse response, Duration? writeTimeout});

/// The outcome of the app for one request: the response, whether to close the connection, and the work after it.
typedef _Outcome = ({RawResponse response, bool close, Future<void> Function()? work, Duration? writeTimeout});

/// The outcome for a forwarded header that can change the path of the request.
const _Outcome _refused = (response: RawResponse(status: 400), close: true, work: null, writeTimeout: null);

/// The outcome if `App.handle` throws. The engine does not throw, thus this is a safety net.
const _Outcome _failed = (response: RawResponse(status: 500), close: false, work: null, writeTimeout: null);

/// Sends one request to [app] on the guarded path of each server adapter, and gives the response to write.
///
/// The steps are:
///
/// 1. If `Host`, `X-Forwarded-Host` or `X-Forwarded-Proto` in [headers] can change the path of the request, the
///    response is a `400` with `Connection: close`. The app does not get the request. See [unsafeUriHeaderOf].
/// 2. Else, put [body] in a [GuardedBody], make the request with [requestOf], and call `App.handle`. If
///    [requestOf] or `App.handle` throws, the response is a `500` with no body.
/// 3. Read the rest of the body. If more than [unreadLimit] bytes remain, or the rest does not come in the time of
///    `GuardedBody.waitAfter`, the response gets `Connection: close`. Thus the client sees a `413`, also if the
///    engine stops to read a chunked body at the limit.
/// 4. Give the after-response work of the request to [afterResponse], if there is work.
///
/// Write the response after this function. This function does not throw.
Future<GuardedAnswer> answerGuarded(
  App<Object?, Object?> app,
  AfterResponseQueue afterResponse, {
  required Map<String, List<String>> headers,
  required Stream<List<int>> body,
  required RawRequest Function(Stream<List<int>> body) requestOf,
  int unreadLimit = GuardedBody.defaultUnreadLimit,
}) async {
  final guarded = GuardedBody(body);
  final outcome = unsafeUriHeaderOf(headers) == null ? await _handle(app, () => requestOf(guarded)) : _refused;
  final wait = GuardedBody.waitAfter(outcome.response.status, limit: app.unreadBodyWait);
  final whole = await guarded.finish(limit: unreadLimit, wait: wait);
  if (outcome.work case final work?) afterResponse.schedule(work);
  final close = outcome.close || !whole;
  return (response: close ? outcome.response.closing() : outcome.response, writeTimeout: outcome.writeTimeout);
}

/// Makes the request with [request], and calls `App.handle`. If one of the two throws, gives the outcome of a `500`.
Future<_Outcome> _handle(App<Object?, Object?> app, RawRequest Function() request) async {
  try {
    final handled = await app.handle(request());
    return (
      response: handled.response,
      close: false,
      work: handled.afterResponse,
      writeTimeout: handled.writeTimeout,
    );
  } on Object {
    return _failed;
  }
}
