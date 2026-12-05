part of 'lambda_runtime.dart';

/// Calls [init] one time. If [init] gives a `Fail` or throws, reports each issue to `/init/error`.
Future<Checked<S>> _start<S>(LambdaRuntimeClient client, LambdaInit<S> init) async {
  final Checked<S> started;
  try {
    started = await init();
  } on Object catch (error, stackTrace) {
    final failure = LambdaError('Runtime.InitError', 'init threw: $error', stackTrace: _lines(stackTrace));
    return _failInit(client, failure, Issues.single(Unexpected(error, stackTrace)));
  }
  return switch (started) {
    Pass() => started,
    Fail(:final issues) => _failInit(client, LambdaError('Runtime.InitError', describeIssues(issues)), issues),
  };
}

/// Gets each next invocation, and answers it with [handle] and the [state]. Stops only if the Runtime API fails.
Future<Checked<void>> _loop<S>(LambdaRuntimeClient client, S state, LambdaHandle<S> handle) async {
  while (true) {
    final Invocation invocation;
    switch (await client.next()) {
      case Pass(:final value):
        invocation = value;
      case Fail(:final issues):
        return Fail(issues);
    }
    if (await _invoke(client, invocation, () => handle(state, invocation)) case Fail(:final issues)) {
      return Fail(issues);
    }
  }
}

/// Answers the [invocation] with the reply of [run], and then runs the work after the response.
///
/// If [run] gives a `Fail` or throws, sends the error of the invocation. Gives a `Fail` only if the Runtime API
/// fails.
Future<Checked<void>> _invoke(
  LambdaRuntimeClient client,
  Invocation invocation,
  Future<Checked<LambdaReply>> Function() run,
) async {
  final LambdaReply reply;
  try {
    switch (await _within(invocation, run)) {
      case Pass(:final value):
        reply = value;
      case Fail(:final issues):
        return await client.error(
          invocation.requestId,
          LambdaError('Runtime.InvocationError', describeIssues(issues)),
        );
    }
  } on Object catch (error, stackTrace) {
    final failure = LambdaError('Runtime.Unexpected', 'handle threw: $error', stackTrace: _lines(stackTrace));
    return client.error(invocation.requestId, failure);
  }
  if (await _send(client, invocation, reply) case Fail(:final issues)) return Fail(issues);
  if (reply.afterResponse case final work?) await _after(invocation, work);
  return Checked.ok;
}

/// Sends the [reply] of the [invocation]: its payload, or its streamed body.
///
/// A failure of the streamed body is a failure of this invocation only. Then the error goes to the log, and the
/// result is a `Pass`.
Future<Checked<void>> _send(LambdaRuntimeClient client, Invocation invocation, LambdaReply reply) async {
  Object? bodyError;
  final sent = switch (reply) {
    StreamedReply(:final body, :final contentType) => client.stream(
      invocation.requestId,
      body.handleError((Object error, StackTrace stackTrace) {
        bodyError = error;
        Error.throwWithStackTrace(error, stackTrace);
      }),
      contentType: contentType,
    ),
    BufferedReply(:final payload) => client.respond(invocation.requestId, payload),
  };
  if (await sent case Fail(:final issues)) {
    // A failure of the body is a failure of this invocation only, not of the Runtime API. Write it to the log,
    // and continue the loop. The work after the response still runs, because the handler finished.
    if (bodyError == null) return Fail(issues);
    _logBodyError(invocation, bodyError);
  }
  return Checked.ok;
}

// A closure sets the error, so the check before the call cannot make its type not null.
void _logBodyError(Invocation invocation, Object? error) => stderr.writeln(
  'cadence: the streamed body of the invocation ${invocation.requestId} failed: ${error ?? 'an unknown error'}',
);

Future<T> _within<T>(Invocation invocation, Future<T> Function() run) =>
    runZoned(run, zoneValues: {LambdaRuntime._invocationKey: invocation});

/// Runs the [work] after the response of [invocation], until it completes or until the margin before the
/// deadline. The client has its response, so an exception of the work does not stop the loop.
Future<void> _after(Invocation invocation, Future<void> Function() work) async {
  final Future<void> done;
  try {
    done = _within(invocation, work).catchError((Object _) {});
  } on Object {
    return;
  }
  final left = invocation.deadline.subtract(LambdaRuntime.afterResponseMargin).difference(DateTime.now().toUtc());
  if (left <= .zero) return;
  await done.timeout(left, onTimeout: () {});
}

/// Reports the [failure] of the start to `/init/error`, and gives the [issues] with the issues of the report.
Future<Fail<Never>> _failInit(LambdaRuntimeClient client, LambdaError failure, Issues issues) async {
  final reported = await client.initError(failure);
  return Fail(switch (reported) {
    Fail(issues: final more) => issues + more,
    Pass() => issues,
  });
}

List<String> _lines(StackTrace stackTrace) =>
    '$stackTrace'.split('\n').where((line) => line.trim().isNotEmpty).toList();
