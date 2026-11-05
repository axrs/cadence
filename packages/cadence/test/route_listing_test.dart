import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

const incoming = RequestContract<String>(name: 'Incoming', read: readNothing);

Object? nameToData(String name) => name;

Route<Object?, String> route(
  String name,
  HttpMethod method,
  String path, {
  Authentication authentication = .required,
  Access access = .none,
  Idempotency idempotency = .none,
}) => Route.of(
  Endpoint<String>(
    name: name,
    method: method,
    path: path,
    incoming: incoming,
    authentication: authentication,
    access: access,
    idempotency: idempotency,
    responses: const {},
  ),
  (deps) => FakeHandler(name),
);

/// An authenticator for the build. The listing does not call it.
final class FakeAuthenticator implements Authenticator<String> {
  @override
  Future<AuthOutcome> authenticate(RawRequest request, String dependencies) async => const Anonymous();
}

final shop = App.build<String, String>(
  authenticator: FakeAuthenticator(),
  work: FakeUnitOfWork<String>(),
  idempotency: IdempotencyKeys(store: (_) => FakeIdempotencyStore()),
  routes: [
    route('GetProduct', HttpMethod.get, '/products/:productId', authentication: .none),
    route(
      'CreateProduct',
      HttpMethod.post,
      '/products',
      access: const Access(scopes: {'products:write', 'products:read'}),
      idempotency: const Idempotency.required(),
    ),
    route(
      'SearchProducts',
      HttpMethod.post,
      '/products/search',
      authentication: .optional,
      idempotency: const Idempotency.notApplicable(reason: 'a search changes nothing'),
    ),
  ],
  root: 'root',
).valueOrNull!;

void main() {
  test('describe lists every route with its declarations, then the anonymous routes', () {
    expect(shop.describe().toString(), '''
METHOD  PATH                   ENDPOINT        AUTH      SCOPES                        IDEMPOTENCY
GET     /products/{productId}  GetProduct      none      -                             -
POST    /products              CreateProduct   required  products:write products:read  required
POST    /products/search       SearchProducts  optional  -                             not applicable: a search changes nothing

Anonymous routes:
  GET /products/{productId} (none)
  POST /products/search (optional)''');
  });

  test('the listing as Data has each route and no warnings', () {
    final data = shop.describe().toData();
    expect(data['warnings'], isEmpty);
    expect((data['routes']! as List)[1], {
      'method': 'POST',
      'path': '/products',
      'endpoint': 'CreateProduct',
      'authentication': 'required',
      'scopes': ['products:write', 'products:read'],
      'idempotency': 'required',
    });
    expect((data['routes']! as List)[2], containsPair('idempotencyReason', 'a search changes nothing'));
  });

  test('anonymous gives the routes that do not require authentication', () {
    expect(shop.describe().anonymous.map((r) => r.endpoint), ['GetProduct', 'SearchProducts']);
  });

  test('the warnings come after the routes, each with its pointer and its reason', () {
    final startup = StartupIssues()..setting('work', const Required(), 'no unit of work is set', severity: .warning);
    final listing = RouteListing([
      RouteEntry.of(shop.routes.first.endpoint),
    ], warnings: startup.warnings);
    expect(
      listing.toString(),
      endsWith('''
Warnings:
  cadence.required /settings/work: work: no unit of work is set'''),
    );
    expect(listing.toData()['warnings'], [
      {'code': 'cadence.required', 'at': '/settings/work', 'reason': 'work: no unit of work is set'},
    ]);
  });

  group('streaming routes', () {
    final streamed = RouteEntry.of(
      const Endpoint<String>(
        name: 'StreamNames',
        method: HttpMethod.get,
        path: '/names',
        incoming: incoming,
        authentication: .none,
        responses: {
          200: ResponseSpec.stream(Contract<String>(name: 'OutgoingName', schema: TextRule(), toData: nameToData)),
        },
      ),
    );

    test('an endpoint with a stream response gives a streaming entry', () {
      expect(streamed.streams, isTrue);
      expect(RouteEntry.of(shop.routes.first.endpoint).streams, isFalse);
      expect(streamed.toData(), containsPair('stream', true));
    });

    test('the listing shows the streaming routes before the warnings, and a runtime adds its warnings', () {
      final listing = RouteListing([streamed]).withWarnings([
        Issue(const Inconsistent(['responses'], 'stream_buffered'), severity: .warning),
      ]);
      expect(listing.streaming.map((route) => route.endpoint), ['StreamNames']);
      expect(listing.toString(), contains('Streaming routes:\n  GET /names\n\nWarnings:\n  cadence.inconsistent'));
    });
  });

  test('an entry has the time limits that its endpoint gives, and no time limits if the endpoint gives none', () {
    const endpoint = Endpoint.get(
      '/slow',
      name: 'GetSlow',
      incoming: RequestContract(name: 'IncomingSlow', read: readNothing),
      authentication: .none,
      timeouts: Timeouts(request: Duration(minutes: 2)),
      responses: {204: ResponseSpec.empty()},
    );
    expect(RouteEntry.of(endpoint).toData(), containsPair('timeouts', {'requestMs': 120000}));
    expect(RouteEntry.of(shop.routes.firstOrNull!.endpoint).toData(), isNot(contains('timeouts')));
  });

  test('an app with no routes gives only the header', () {
    final empty = App.build<String, String>(
      routes: [],
      root: 'root',
      work: FakeUnitOfWork<String>(),
      idempotency: IdempotencyKeys(store: (_) => FakeIdempotencyStore()),
    ).valueOrNull!;
    expect(empty.describe().toString(), 'METHOD  PATH  ENDPOINT  AUTH  SCOPES  IDEMPOTENCY');
    expect(empty.describe().routes, isEmpty);
  });
}
