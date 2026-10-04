import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_cbor/cadence_cbor.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

/// An action handler that rejects each request with two issues.
final class RejectHandler extends ActionHandler<String> {
  const RejectHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.reject(
    Issues.of(Issue(const Required(), at: IssuePath.body.append(const FieldKey('name'))), [
      Issue(
        const TypeMismatch(expected: DataType.integer, received: DataType.string),
        at: IssuePath.body.append(const FieldKey('count')),
      ),
    ]),
  );
}

App<String, String> app(CborCodec cbor) => App.build<String, String>(
  routes: [
    Route<String, String>.of(
      const Endpoint<String>(
        name: 'GetReport',
        method: HttpMethod.get,
        path: '/reports/:id',
        incoming: RequestContract<String>(name: 'Incoming', read: readNothing),
        authentication: Authentication.none,
        responses: {},
      ),
      (deps) => const RejectHandler(),
    ),
  ],
  root: 'root',
  codecs: CodecRegistry([const JsonCodec(), cbor], fallback: const JsonCodec()),
).valueOrNull!;

Future<RawResponse> get(App<String, String> app, String accept) async => (await app.handle(
  RawRequest(
    method: HttpMethod.get,
    uri: Uri.parse('/reports/rpt_1'),
    headers: const Headers.empty().add('accept', accept),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: 'req_1', source: 'test'),
  ),
)).response;

void main() {
  final cbor = app(const CborCodec());

  test('Accept: application/cbor gives application/problem+cbor with the Data of the JSON problem', () async {
    final json = await get(cbor, 'application/json');
    final res = await get(cbor, 'application/cbor');
    expect((res.status, res.body.contentType), (400, 'application/problem+cbor'));
    final data = const CborCodec().decode(Uint8List.fromList(res.body.bytes!)).valueOrNull;
    expect(
      Data.equals(data, const JsonCodec().decode(Uint8List.fromList(json.body.bytes!)).valueOrNull),
      isTrue,
      reason: '$data',
    );
    expect(data, containsPair('status', 400));
    expect(
      [for (final issue in (data! as Map)['issues'] as List) ((issue as Map)['code'], issue['pointer'])],
      [('cadence.required', '/body/name'), ('cadence.type_mismatch', '/body/count')],
    );
  });

  test('Accept: application/problem+cbor also chooses the CBOR codec for a problem', () async {
    final res = await get(cbor, 'application/problem+cbor');
    expect(res.body.contentType, 'application/problem+cbor');
  });

  test('problemType can be application/cbor, and the problem keeps the shape of RFC 9457', () async {
    final plain = app(const CborCodec(problemType: MediaType('application', 'cbor')));
    final res = await get(plain, 'application/cbor');
    expect(res.body.contentType, 'application/cbor');
    expect(
      const CborCodec().decode(Uint8List.fromList(res.body.bytes!)).valueOrNull,
      containsPair('title', isA<String>()),
    );
  });
}
