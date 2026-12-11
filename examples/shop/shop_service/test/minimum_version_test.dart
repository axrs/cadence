/// Tests `MinimumVersionInterceptor` in the app of a local root: the versions that continue, and the `400` of an old
/// client.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_xml/cadence_xml.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/shop_app.dart';

/// The codecs of the app: JSON and XML.
final _codecs = CodecRegistry(const [JsonCodec(), XmlCodec()], fallback: const JsonCodec());

/// The app of a local root with the minimum version 3, or with no minimum if [withMinimum] is `false`.
Future<App<ShopRoot, ShopDeps>> _app({bool withMinimum = true}) async {
  final root = (await localRoot(minimumClientVersion: withMinimum ? 3 : null)).valueOrNull!;
  return buildShopApp(
    root,
    auth: staffAuthenticator(),
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
    codecs: _codecs,
  ).valueOrNull!;
}

/// Sends the [request] to the [app], and reads the response.
Future<MkResponse> _send(App<ShopRoot, ShopDeps> app, MkRequest request) async {
  final handled = await app.handle(request.toRaw(codecs: app.codecs).valueOrNull!);
  return MkResponse.read(handled, codecs: app.codecs);
}

/// The single issue of the problem in [response].
Map<Object?, Object?> _issue(MkResponse response) =>
    ((response.data! as Map)['issues'] as List).single as Map<Object?, Object?>;

/// A `GET` of `prd_1`, with the header `Api-Version` if [version] is not `null`.
MkRequest _get({String? version}) {
  final request = MkRequest.get('/products/prd_1');
  return version == null ? request : request.header('api-version', version);
}

void main() {
  test('a client at the minimum version or later gets the product', () async {
    final app = await _app();
    expect(await _send(app, _get(version: '3')), hasStatus(200));
    expect(await _send(app, _get(version: '12')), hasStatus(200));
  });

  test('an older client gets 400 with the minimum, before the route runs', () async {
    final response = await _send(await _app(), _get(version: '2'));
    expect(response, hasStatus(400));
    expect(response.trace.terminalNode, Node.intercepted);
    expect(_issue(response), {
      'code': ClientUpgradeRequired.info.code,
      'source': 'header',
      'pointer': '/header/api-version',
      'message': 'Upgrade the app to version 3 or later',
      'params': {'minimum': 3, 'version': 2},
    });
  });

  for (final (name, request) in [
    ('a missing header', _get()),
    ('the version three', _get(version: 'three')),
    ('the version -4', _get(version: '-4')),
    ('the version 3.1', _get(version: '3.1')),
  ]) {
    test('$name gets 400 with the minimum version', () async {
      final response = await _send(await _app(), request);
      expect(response, hasStatus(400));
      expect(_issue(response)['params'], {'minimum': 3});
    });
  }

  test('the problem is in XML if the client asks for XML', () async {
    final response = await _send(await _app(), _get(version: '2').accept('application/xml'));
    expect(response, hasStatus(400));
    expect(response.contentType?.toString(), 'application/problem+xml');
    expect(utf8.decode(response.bytes), contains(ClientUpgradeRequired.info.code));
  });

  test('with no minimum in the root, each request continues', () async {
    final app = await _app(withMinimum: false);
    expect(await _send(app, _get()), hasStatus(200));
    expect(await _send(app, _get(version: '1')), hasStatus(200));
  });

  test('allowMissing lets a request with no header continue, and skip leaves an endpoint out', () async {
    final encoder = ReplyEncoder(_codecs);
    Future<int> status(MinimumVersionInterceptor<ShopDeps> interceptor, MkRequest request) async {
      final app = MkApp<ShopDeps>(
        routes: shopRoutes,
        deps: ShopDeps.fake(),
        authenticator: staffAuthenticator(),
        interceptors: [interceptor],
        strict: false,
      );
      return (await app.send(request)).status;
    }

    final missing = MinimumVersionInterceptor<ShopDeps>(minimumOf: (_) => 3, encoder: encoder, allowMissing: true);
    expect(await status(missing, MkRequest.get('/products/prd_1')), 404);
    expect(await status(missing, _get(version: '2')), 400);
    final skip = MinimumVersionInterceptor<ShopDeps>(minimumOf: (_) => 3, encoder: encoder, skip: {'GetProduct'});
    expect(await status(skip, _get(version: '2')), 404);
    expect(await status(skip, MkRequest.get('/products')), 400);
  });
}
