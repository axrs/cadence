part of 'mk_app.dart';

/// The steps of [MkApp.send]: the raw request, and the checks of strict mode.
extension _SendSteps<D> on MkApp<D> {
  /// Gives the raw form of the [request], with the next request id. A request that does not encode fails the test.
  RawRequest _rawOf(MkRequest request) {
    final id = 'req_${_requestIds.length + 1}';
    _requestIds.add(id);
    return switch (request.toRaw(codecs: app.codecs, versions: app.versions, requestId: id)) {
      Pass(:final value) => value,
      Fail(:final issues) => fail('$request does not encode:\n${_list(issues)}'),
    };
  }

  /// Records the coverage of the issues, and fails the test if the [handled] response breaks a strict rule.
  void _checkStrict(MkRequest request, Handled handled) {
    coverage?.record(app.routes, handled);
    final problems = strictProblems(app.routes, handled, rateLimits: app.rateLimits, namespace: app.namespace);
    if (problems.isEmpty) return;
    fail(
      'Strict mode: $request gave ${handled.response.status}, and ${problems.length} problem(s):\n'
      '${problems.map((problem) => '  - $problem').join('\n')}\n'
      '${_thrown(handled.trace.requestId)}'
      'Give MkApp(strict: false) only to test a response that the app must not give.',
    );
  }

  /// Gives the message and the first frames of the stack of each exception that the request [requestId] threw.
  ///
  /// The text comes from the error lines of [logs]. If the request threw no exception, the text is empty.
  String _thrown(String requestId) => [
    for (final record in logs)
      if (record.fields case {'requestId': final String id, 'error': final String error} when id == requestId)
        [
          '  The exception: $error',
          if (record.fields['stackTrace'] case final String stack)
            for (final frame in stack.split('\n').where((line) => line.trim().isNotEmpty).take(_frames))
              '    ${frame.trim()}',
        ].join('\n'),
  ].map((text) => '$text\n').join();
}

/// The number of the frames of a stack that a failure of strict mode shows.
const _frames = 5;

String _list(Issues issues) => issues.describe(prefix: '  - ');
