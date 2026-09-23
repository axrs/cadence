/// The whole engine of an app in memory, with no transport.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart' show fail;

import 'mk_request.dart';
import 'mk_response.dart';
import 'strict_check.dart';

/// An app for a test. It makes the app with `App.build`, and sends each [MkRequest] through the full engine.
///
/// ```dart
/// final app = MkApp(routes: [GetProductHandler.route], dependencies: ShopDeps.fake(products: store));
/// final res = await app.send(MkRequest.get('/products/prd_1'));
/// expect(res, hasStatus(200));
/// ```
///
/// The root dependencies and the request dependencies are the same [dependencies] of the type [D]. A unit of work
/// can bind a different `D` for each request.
///
/// Strict mode is on by default. Then a request fails the test in these cases:
///
/// - The app gives an internal issue, for example from the safety net or from an outgoing contract. Strict mode
///   sets the outgoing `ContractPolicy` to `fail`.
/// - The status or an issue of the response is not in the documents of the endpoint (`documentedIssues` and
///   `responses`). The message gives the line to add.
///
/// Warning: Use `MkApp` only in a test. If `App.build` fails, or if a request does not encode, `MkApp` fails the
/// test.
final class MkApp<D> {
  /// Makes the app with `App.build`.
  ///
  /// If the build fails, the test fails, and the message lists all startup issues. Each parameter has the same
  /// meaning as in `App.build`. The default [observability] keeps the log lines in [logs], and does not print them.
  /// If [strict] is `false`, `MkApp` does not do the checks of strict mode, and keeps the outgoing policy of
  /// [contracts].
  factory MkApp({
    required List<Route<Object?, D>> routes,
    required D dependencies,
    Authenticator<D>? authenticator,
    UnitOfWork<D, D>? work,
    CommitWhen? commitWhen,
    EffectRegistry<D> effects = const EffectRegistry.none(),
    CodecRegistry? codecs,
    SystemPolicy system = const SystemPolicy(),
    SecurityPolicy security = const SecurityPolicy.strict(),
    ContractPolicy contracts = const ContractPolicy(),
    IssueMessages messages = const EnglishIssueMessages(),
    Observability? observability,
    List<Interceptor<D>> interceptors = const [],
    bool strict = true,
  }) {
    final logs = <String>[];
    final built = App.build<D, D>(
      routes: routes,
      root: dependencies,
      work: work,
      commitWhen: commitWhen,
      effects: effects,
      authenticator: authenticator,
      codecs: codecs,
      system: system,
      security: security,
      contracts: strict
          ? ContractPolicy(
              maxKeysPerObject: contracts.maxKeysPerObject,
              maxItemsPerList: contracts.maxItemsPerList,
              maxIssues: contracts.maxIssues,
            )
          : contracts,
      messages: messages,
      observability: observability ?? Observability(logs: LogPolicy.json(write: logs.add)),
      interceptors: interceptors,
    );
    return switch (built) {
      Pass(:final value) => MkApp._(value, logs, strict: strict),
      Fail(:final issues) => fail('App.build failed with ${issues.length} issue(s):\n${_list(issues)}'),
    };
  }

  MkApp._(this.app, this.logs, {required this.strict});

  /// The app that `App.build` made.
  final App<D, D> app;

  /// The log lines of the app, in order, if the test did not give an `observability`.
  final List<String> logs;

  /// Whether the checks of strict mode apply to each request.
  final bool strict;

  var _count = 0;

  /// The dependencies of the app.
  D get dependencies => app.root;

  /// The startup warnings of the app.
  List<Issue> get warnings => app.warnings;

  /// Sends the [request] through the engine, and reads the response.
  ///
  /// Each request gets the next request id: `req_1`, `req_2` and so on. If the Data of the request does not encode,
  /// the test fails.
  ///
  /// The after-response work of the request, for example the `afterCommit` effects, is done before this method
  /// returns. Thus a test can check the work at once.
  Future<MkResponse> send(MkRequest request) async {
    final raw = switch (request.toRaw(codecs: app.codecs, requestId: 'req_${++_count}')) {
      Pass(:final value) => value,
      Fail(:final issues) => fail('$request does not encode:\n${_list(issues)}'),
    };
    final handled = await app.handle(raw);
    await handled.afterResponse?.call();
    if (strict) {
      final problems = strictProblems(handled, app.routes);
      if (problems.isNotEmpty) {
        fail(
          'Strict mode: $request gave ${handled.response.status}, and ${problems.length} problem(s):\n'
          '${problems.map((problem) => '  - $problem').join('\n')}\n'
          'Give MkApp(strict: false) only to test a response that the app must not give.',
        );
      }
    }
    return MkResponse.read(handled, codecs: app.codecs);
  }

  /// Sends all [requests] at the same time, and gives the responses in the sequence of [requests].
  ///
  /// The requests get their ids in the sequence of [requests]. Their steps interleave at each `await`. Use this
  /// method to test that two requests do not share a unit of work. If one request fails the test, the result
  /// fails.
  Future<List<MkResponse>> sendConcurrently(List<MkRequest> requests) => Future.wait([
    for (final request in requests) send(request),
  ]);

  static String _list(Issues issues) => [
    for (final issue in issues)
      [
        '  - ${issue.code}',
        if (issue.pointer case final pointer?) ' at $pointer',
        switch (issue.hint) {
          Because(:final reason) => ': $reason',
          final hint? => ': $hint',
          null => '',
        },
      ].join(),
  ].join('\n');

  @override
  String toString() => 'MkApp(${app.routes.length} routes)';
}
