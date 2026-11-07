/// The test fixture of the shop service.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';

/// Makes an `MkApp` of the shop service, with all parts connected.
///
/// Each test starts with one call, for example `shopApp(dependencies: ShopDeps.fake(products: store))`.
///
/// - [routes]: the default is all routes, [shopRoutes]. Give fewer routes to test one route alone.
/// - [dependencies]: the default is `ShopDeps.fake()`, with an empty store in memory for each store.
/// - [work]: the default is a new `FakeUnitOfWork`. Give one to examine its log or to cause a failure.
/// - [outbox]: the default is a new `FakeOutboxStore`, for the effects of [shopEffects]. Read it with `app.outbox`.
/// - [afterResponse]: the default runs the work after the response before `send` returns.
/// - [authenticator]: the default is [staffAuthenticator], a [publisher] with the scope `products:write`.
/// - [strict]: the default is `true`. Give `false` only to test a response that the app must not give, for
///   example a `500`.
MkApp<ShopDeps> shopApp({
  List<Route<Object?, ShopDeps>>? routes,
  ShopDeps? dependencies,
  FakeUnitOfWork<ShopDeps>? work,
  OutboxStore? outbox,
  AfterResponseMode afterResponse = .beforeSendReturns,
  Authenticator<ShopDeps>? authenticator,
  Observability? observability,
  CodecRegistry? codecs,
  bool strict = true,
}) => MkApp(
  routes: routes ?? shopRoutes,
  dependencies: dependencies ?? ShopDeps.fake(),
  work: work ?? FakeUnitOfWork<ShopDeps>(),
  effects: EffectHandling(registry: shopEffects, outbox: outbox == null ? null : (_) => outbox),
  afterResponse: afterResponse,
  authenticator: authenticator ?? staffAuthenticator(),
  observability: observability,
  codecs: codecs,
  strict: strict,
);

/// A member of the catalog staff who can make and publish products.
const publisher = StaffUser('usr_publisher', catalogRole: .publisher);

/// An authenticator that makes each caller the [user], with the scope `products:write`.
///
/// The default [user] is [publisher]. The routes with no authentication do not call the authenticator.
Authenticator<ShopDeps> staffAuthenticator([StaffUser user = publisher]) =>
    MkAuthenticator<ShopDeps>.as(user, scopes: {'products:write'});
