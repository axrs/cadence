/// The app: the routes and the settings of a service, and the entry point for each request.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../codec/codec_registry.dart';
import '../codec/json_codec.dart';
import '../http/accept_header.dart';
import '../http/raw_request.dart';
import '../http/raw_response.dart';
import '../reply/reply.dart';
import '../reply/reply_encoder.dart';
import '../route/route.dart';
import '../route/route_table.dart';
import 'route_listing.dart';
import 'startup_issues.dart';

/// A service with its routes and settings. Every adapter gives each request to [call].
///
/// [R] is the type of the root dependencies, which the app makes one time for each process. [D] is the type of the
/// dependencies of one request. The route factories get a `D`. cadence does not look into `R` or `D`.
final class App<R, D> {
  App._(this.root, this._table, this.codecs, this.warnings, this._encoder);

  /// Makes the app, and does all startup checks.
  ///
  /// If a check finds an error, the result is a `Fail` with the issues of all checks. Each issue tells its route or
  /// its setting (see `StartupIssues`). This method does no I/O, so a tool can make the app with fake
  /// dependencies.
  ///
  /// The parameters are:
  ///
  /// - [routes]: the routes of the app.
  /// - [root]: the root dependencies.
  /// - [codecs]: the codecs of the app. The default is JSON only.
  /// - [messages]: the messages and the titles of the problems.
  static Checked<App<R, D>> build<R, D>({
    required List<Route<Object?, D>> routes,
    required R root,
    CodecRegistry? codecs,
    IssueMessages messages = const EnglishIssueMessages(),
  }) {
    final startup = StartupIssues();
    final table = startup.take(RouteTable.build(routes));
    final registry = codecs ?? CodecRegistry(const [JsonCodec()], fallback: const JsonCodec());
    return startup.finish(
      () => App._(root, table!, registry, startup.warnings, ReplyEncoder(registry, messages: messages)),
    );
  }

  /// The root dependencies.
  final R root;

  /// The codecs of the app.
  final CodecRegistry codecs;

  /// The warnings of the startup checks. They did not stop the build. Show them in the start log.
  final List<Issue> warnings;

  final RouteTable<D> _table;
  final ReplyEncoder _encoder;

  /// The routes of the app, in the sequence that [build] got them.
  List<Route<Object?, D>> get routes => _table.routes;

  /// Gives the listing of the routes and the startup warnings. Write it to the start log, so a person can see what
  /// the app has.
  RouteListing describe() => RouteListing([
    for (final route in _table.routes) RouteEntry.of(route.endpoint),
  ], warnings: warnings);

  /// Gives the response for [request]. This method does not throw.
  ///
  /// The decision engine is not complete. Thus the method gives these responses:
  ///
  /// - If no route has the path, the response is a `404` problem with `cadence.not_found`.
  /// - If a route has the path, the response is `501` with no body.
  ///
  /// If an exception occurs, the response is a `500` problem that shows only `cadence.internal`.
  Future<RawResponse> call(RawRequest request) async {
    try {
      return _answer(request);
    } on Object catch (error, stackTrace) {
      return _encoder.encode(Reply.fail(Unexpected(error, stackTrace)), requestId: request.meta.requestId).response;
    }
  }

  RawResponse _answer(RawRequest request) {
    final accept = AcceptHeader.parse(request.header('accept'));
    return switch (_table.find(request.method, request.uri.path)) {
      // The SYSTEM phase and the handlers replace this temporary response.
      RouteMatched() || MethodNotAllowed() => const RawResponse(status: 501),
      RouteNotFound() =>
        _encoder
            .encode(Reply.fail(const NotFound('route')), accept: accept, requestId: request.meta.requestId)
            .response,
    };
  }

  @override
  String toString() => 'App(${_table.routes.length} routes)';
}
