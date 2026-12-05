part of 'mk_app.dart';

/// The root of an app for each request, for `MkApp.of` with an app whose root is not its dependencies.
///
/// A request gets the root of the app, or the root that an interceptor gave with `withRoot`.
/// The dependencies of a test app, and the work, the interceptors and the `unbound` function that it takes
/// from an app.
typedef _TestRoot<T> = ({
  T deps,
  UnitOfWork<T, T>? appWork,
  List<Interceptor<T>> interceptors,
  T Function(T root)? appUnbound,
});

final class _Roots<R> {
  _Roots(this.root);

  /// The root of the app.
  final R root;

  /// The root that an interceptor gave, by the id of the request.
  final _given = <String, R>{};

  /// Gives the root of the request [requestId].
  R of(String requestId) => _given.containsKey(requestId) ? _given[requestId] as R : root;

  /// Keeps the [given] root of the request [requestId].
  void give(String requestId, R given) {
    if (identical(given, root) && !_given.containsKey(requestId)) return;
    _given[requestId] = given;
  }
}

/// The unit of work of an app with the root [R], for a test app whose root is the dependencies [T].
///
/// The work begins with the root of the request in [roots], not with the root of the test app.
final class _RootWork<R, T> implements UnitOfWork<T, T> {
  _RootWork(this.work, this.roots);

  /// The unit of work of the app.
  final UnitOfWork<R, T> work;

  /// The root of each request.
  final _Roots<R> roots;

  @override
  Future<Checked<Work<T>>> begin(T root, {required String requestId, WorkOptions options = const WorkOptions()}) =>
      work.begin(roots.of(requestId), requestId: requestId, options: options);

  @override
  RetryPolicy get retry => work.retry;

  @override
  T Function(T root)? get unbound => switch (work.unbound) {
    final make? => (_) => make(roots.root),
    null => null,
  };
}

/// An interceptor of an app with the root [R], for a test app whose root is the dependencies [T].
///
/// The interceptor gets the root of the request in [roots]. If it gives a different root to `next`, [roots] keeps it.
final class _RootInterceptor<R, T> implements Interceptor<T> {
  _RootInterceptor(this.interceptor, this.roots);

  /// The interceptor of the app.
  final Interceptor<R> interceptor;

  /// The root of each request.
  final _Roots<R> roots;

  @override
  Future<RawResponse> intercept(Exchange<T> exchange, Next<T> next) {
    final id = exchange.request.meta.requestId;
    return interceptor.intercept(_withRoot(exchange, roots.of(id)), (given) {
      roots.give(id, given.root);
      return next(_withRoot(given, exchange.root));
    });
  }
}

/// Gives the [exchange] with the [root], also if the type of the root changes.
Exchange<B> _withRoot<A, B>(Exchange<A> exchange, B root) => Exchange(
  request: exchange.request,
  endpoint: exchange.endpoint,
  pathParameters: exchange.pathParameters,
  root: root,
  trace: exchange.trace,
  version: exchange.version,
);
