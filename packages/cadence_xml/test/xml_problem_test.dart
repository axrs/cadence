import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_xml/cadence_xml.dart';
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

final app = App.build<String, String>(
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
  codecs: CodecRegistry(const [JsonCodec(), XmlCodec()], fallback: const JsonCodec()),
).valueOrNull!;

Future<RawResponse> get(String accept) async => (await app.handle(
  RawRequest(
    method: HttpMethod.get,
    uri: Uri.parse('/reports/rpt_1'),
    headers: const Headers.empty().add('accept', accept),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: 'req_1', source: 'test'),
  ),
)).response;

void main() {
  test('Accept: application/xml gives application/problem+xml in the namespace of RFC 9457', () async {
    final res = await get('application/xml');
    expect((res.status, res.body.contentType), (422, 'application/problem+xml'));
    final text = utf8.decode(res.body.bytes!);
    expect(text, startsWith('<?xml version="1.0" encoding="UTF-8"?><problem xmlns="urn:ietf:rfc:7807">'));
    expect(text, contains('<status>422</status>'));
    expect(text, contains('<issues><i><code>cadence.required</code>'));
  });

  test('the problem decodes to the Data of the JSON problem, as texts', () async {
    final json = const JsonCodec().decode(Uint8List.fromList((await get('application/json')).body.bytes!)).valueOrNull;
    final xml = const XmlCodec().decode(Uint8List.fromList((await get('application/xml')).body.bytes!)).valueOrNull;
    expect(xml, _texts(json));
  });

  test('Accept: application/problem+xml also chooses the XML codec for a problem', () async {
    expect((await get('application/problem+xml')).body.contentType, 'application/problem+xml');
  });
}

/// The Data of [data] with each scalar as its text, as an XML body gives it.
Object? _texts(Object? data) => switch (data) {
  final Map<String, Object?> map => {for (final MapEntry(:key, :value) in map.entries) key: _texts(value)},
  final List<Object?> list => [for (final item in list) _texts(item)],
  null => null,
  _ => '$data',
};
