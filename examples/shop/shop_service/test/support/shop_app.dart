/// The test fixture of the shop service.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';

/// Makes an `MkApp` of the shop service, with all parts connected.
///
/// Each test starts with one call, for example `shopApp(dependencies: ShopDeps.fake(products: store))`.
///
/// - [routes]: the default is all routes. Give fewer routes to test one route alone.
/// - [dependencies]: the default is `ShopDeps.fake()`, with an empty store in memory for each store.
/// - [work]: the default is a new `FakeUnitOfWork`. Give one to examine its log or to cause a failure.
/// - [authenticator]: the default is an anonymous caller.
/// - [strict]: the default is `true`. Give `false` only to test a response that the app must not give, for
///   example a `500`.
MkApp<ShopDeps> shopApp({
  List<Route<Object?, ShopDeps>> routes = shopRoutes,
  ShopDeps? dependencies,
  FakeUnitOfWork<ShopDeps>? work,
  Authenticator<ShopDeps>? authenticator,
  Observability? observability,
  CodecRegistry? codecs,
  bool strict = true,
}) => MkApp(
  routes: routes,
  dependencies: dependencies ?? ShopDeps.fake(),
  work: work ?? FakeUnitOfWork<ShopDeps>(),
  authenticator: authenticator ?? MkAuthenticator<ShopDeps>.anonymous(),
  observability: observability,
  codecs: codecs,
  strict: strict,
);
