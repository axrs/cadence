/// The whole engine of an app in memory, with no transport.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart' show fail;

import 'mk_request.dart';
import 'mk_response.dart';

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
/// Warning: Use `MkApp` only in a test. If `App.build` fails, or if a request does not encode, `MkApp` fails the
/// test.
final class MkApp<D> {
  /// Makes the app with `App.build`.
  ///
  /// If the build fails, the test fails, and the message lists all startup issues. Each parameter has the same
  /// meaning as in `App.build`. The default [observability] keeps the log lines in [logs], and does not print them.
  factory MkApp({
    required List<Route<Object?, D>> routes,
    required D dependencies,
    Authenticator<D>? authenticator,
    UnitOfWork<D, D>? work,
    CommitWhen? commitWhen,
    EffectRegistry<D> effects = const EffectRegistry.none(),
    CodecRegistry? codecs,
    SystemPolicy system = const SystemPolicy(),
    ContractPolicy contracts = const ContractPolicy(),
    IssueMessages messages = const EnglishIssueMessages(),
    Observability? observability,
    List<Interceptor<D>> interceptors = const [],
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
      contracts: contracts,
      messages: messages,
      observability: observability ?? Observability(logs: LogPolicy.json(write: logs.add)),
      interceptors: interceptors,
    );
    return switch (built) {
      Pass(:final value) => MkApp._(value, logs),
      Fail(:final issues) => fail('App.build failed with ${issues.length} issue(s):\n${_list(issues)}'),
    };
  }

  MkApp._(this.app, this.logs);

  /// The app that `App.build` made.
  final App<D, D> app;

  /// The log lines of the app, in order, if the test did not give an `observability`.
  final List<String> logs;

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
    return MkResponse.read(handled, codecs: app.codecs);
  }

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
