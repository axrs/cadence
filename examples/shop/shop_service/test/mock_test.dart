import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/build_shop_app.dart';
import 'package:shop_service/roots.dart';
import 'package:test/test.dart';

/// The tokens of the local staff, from the least access to the most. The test uses the first one that the route
/// accepts.
const kStaffTokens = [
  null,
  'local-viewer',
  'local-editor',
  'local-publisher',
  'local-admin',
  'local-owner',
  'local-agent',
];

/// Sends the [request] with each staff token in turn, and gives the first response that the access allows.
Future<MkResponse?> _sendAsStaff(Future<MkResponse> Function(MkRequest) send, MkRequest request) async {
  MkResponse? res;
  for (final token in kStaffTokens) {
    res = await send(token == null ? request : request.header('authorization', 'Bearer $token'));
    if (res.status != 401 && res.status != 403) return res;
  }
  return res;
}

void main() {
  final root = toolingRoot();
  final app = mockApp(buildShopApp(root, auth: devAuthenticator(root)).valueOrNull!).valueOrNull!;

  Future<MkResponse> send(MkRequest request) async {
    final raw = request.toRaw(codecs: app.codecs, versions: app.versions, requestId: 'req_1').valueOrNull!;
    return MkResponse.read(await app.handle(raw), codecs: app.codecs, namespace: app.namespace);
  }

  for (final Route(:endpoint) in app.routes.where((route) => !route.hidden)) {
    test('the mock of ${endpoint.name} gives its documented response for a sample request', () async {
      // A front end sends the headers that the endpoint requires: a version for If-Match, and a key.
      final request = MkRequest.sample(
        endpoint,
      ).valueOrNull!.header('if-match', '"1"').header('idempotency-key', '5f0c8a2e-9b1d-4c3e-8f7a-000000000001');
      final res = await _sendAsStaff(send, request);
      expect(res, hasStatus(MockServerHandler.defaultStatusOf(endpoint)!), reason: '${res?.data ?? 'no response'}');
    });
  }
}
