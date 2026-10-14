/// The invocation loop of the custom runtime of AWS Lambda.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'invocation.dart';
import 'lambda_error.dart';
import 'runtime_client.dart';

/// The answer of one invocation: the [payload] of the response, and the work after the response.
final class LambdaReply {
  /// Makes the answer with the [payload]. The runtime runs [afterResponse] after it sends the payload.
  const LambdaReply(this.payload, {this.afterResponse});

  /// The response of the invocation. The client encodes it as JSON.
  final Object? payload;

  /// The work after the response, for example the `afterCommit` effects, or `null`.
  final Future<void> Function()? afterResponse;
}

/// Makes the state of a warm execution environment, for example the `App`. The runtime calls it one time.
typedef LambdaInit<S> = FutureOr<Checked<S>> Function();

/// Answers one [invocation] with the [state] of [LambdaInit].
///
/// A `Fail` goes to `/invocation/{id}/error`. Give a `Fail` only if the runtime cannot make a response, for example
/// if the event cannot be decoded. An HTTP failure is a response.
typedef LambdaHandle<S> = Future<Checked<LambdaReply>> Function(S state, Invocation invocation);

/// The invocation loop of the custom runtime of AWS Lambda.
final class LambdaRuntime {
  /// Makes the runtime with the [client] of the Runtime API.
  LambdaRuntime(this.client);

  /// Makes the runtime with the Runtime API of `AWS_LAMBDA_RUNTIME_API` in [environment].
  ///
  /// The default [environment] is the environment of the process. If the variable is not set, the runtime has no
  /// client, and [serveInvocations] gives a `Fail`.
  factory LambdaRuntime.fromEnvironment([Map<String, String>? environment]) {
    final api = (environment ?? Platform.environment)['AWS_LAMBDA_RUNTIME_API'];
    return api == null ? LambdaRuntime._none() : LambdaRuntime(HttpLambdaRuntimeClient(api));
  }

  LambdaRuntime._none() : client = null;

  /// The client of the Runtime API, or `null` if `AWS_LAMBDA_RUNTIME_API` is not set.
  final LambdaRuntimeClient? client;

  /// Runs the loop. It does these steps:
  ///
  /// 1. It calls [init] one time. If [init] gives a `Fail` or throws, it reports every issue to `/init/error`, and
  ///    gives a `Fail`. Then Lambda stops the execution environment.
  /// 2. For each invocation, it calls [handle] and sends the payload of the reply to `/invocation/{id}/response`.
  ///    If [handle] gives a `Fail` or throws, it sends the error to `/invocation/{id}/error`.
  /// 3. After the response, it runs the work after the response of the reply. Then it gets the next invocation.
  ///
  /// The loop stops only if the Runtime API fails. Then the method gives a `Fail` with the issues of the client.
  /// The bootstrap must then stop with an exit code that is not zero. This method does not throw.
  Future<Checked<void>> serveInvocations<S>({required LambdaInit<S> init, required LambdaHandle<S> handle}) async {
    final client = this.client;
    if (client == null) {
      return Fail(
        Issues.single(const Unavailable(), hint: const Because('Set AWS_LAMBDA_RUNTIME_API to the Runtime API.')),
      );
    }
    final Checked<S> started;
    try {
      started = await init();
    } on Object catch (error, stackTrace) {
      final failure = LambdaError('Runtime.InitError', 'init threw: $error', stackTrace: _lines(stackTrace));
      return _failInit(client, failure, Issues.single(Unexpected(error, stackTrace)));
    }
    final S state;
    switch (started) {
      case Pass(:final value):
        state = value;
      case Fail(:final issues):
        return _failInit(client, LambdaError('Runtime.InitError', describeIssues(issues)), issues);
    }
    while (true) {
      final Invocation invocation;
      switch (await client.next()) {
        case Pass(:final value):
          invocation = value;
        case Fail(:final issues):
          return Fail(issues);
      }
      final LambdaReply reply;
      try {
        switch (await handle(state, invocation)) {
          case Pass(:final value):
            reply = value;
          case Fail(:final issues):
            final failure = LambdaError('Runtime.InvocationError', describeIssues(issues));
            if (await client.error(invocation.requestId, failure) case Fail(:final issues)) return Fail(issues);
            continue;
        }
      } on Object catch (error, stackTrace) {
        final failure = LambdaError('Runtime.Unexpected', 'handle threw: $error', stackTrace: _lines(stackTrace));
        if (await client.error(invocation.requestId, failure) case Fail(:final issues)) return Fail(issues);
        continue;
      }
      if (await client.respond(invocation.requestId, reply.payload) case Fail(:final issues)) return Fail(issues);
      if (reply.afterResponse case final work?) {
        try {
          await work();
        } on Object {
          // The client has its response. Work after the response must not stop the loop.
        }
      }
    }
  }

  static Future<Checked<void>> _failInit(LambdaRuntimeClient client, LambdaError failure, Issues issues) async {
    final reported = await client.initError(failure);
    return Fail(switch (reported) {
      Fail(issues: final more) => issues + more,
      Pass() => issues,
    });
  }

  static List<String> _lines(StackTrace stackTrace) =>
      '$stackTrace'.split('\n').where((line) => line.trim().isNotEmpty).toList();
}

/// Gives one line for each issue of [issues]: the code, the pointer and the hint.
String describeIssues(Issues issues) => [
  for (final issue in issues)
    [
      issue.code,
      if (issue.pointer case final pointer?) ' at $pointer',
      switch (issue.hint) {
        Because(:final reason) => ': $reason',
        final hint? => ': $hint',
        null => '',
      },
    ].join(),
].join('\n');
