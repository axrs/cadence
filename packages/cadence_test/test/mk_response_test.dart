import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/products_app.dart';

void main() {
  test('a 200 has the status, the headers, the media type and the decoded Data', () async {
    final res = await send(MkRequest.get('/products/prd_1'));
    expect(res.status, 200);
    expect(res.headers.first('x-request-id'), 'req_test');
    expect(res.contentType?.essence, 'application/json');
    expect(res.data, {'id': 'prd_1', 'name': 'Lamp'});
    expect(res.issues, isNull);
    expect(res.trace.terminalNode, Node.toContent);
  });

  test('as parses the Data with the public contract', () async {
    final res = await send(MkRequest.get('/products/prd_1'));
    final product = res.as(Product.contract).valueOrNull!;
    expect((product.id, product.name), ('prd_1', 'Lamp'));
  });

  test('a 404 problem has its Data, and the typed issues of the node that ended the request', () async {
    final res = await send(MkRequest.get('/products/prd_404'));
    expect(res.status, 404);
    expect(res.contentType?.essence, 'application/problem+json');
    expect((res.data! as Map)['status'], 404);
    final issue = res.issues!.single;
    expect(issue.kind, isA<NotFound>());
    expect((issue.kind as NotFound).id, 'prd_404');
    expect(res.as(Product.contract).isFail, isTrue);
  });

  test('a 422 has every issue, and the issues agree with the problem body', () async {
    final res = await send(MkRequest.get('/products/nope?limit=99'));
    expect(res.status, 422);
    expect([for (final issue in res.issues!) issue.pointer], ['/path/id', '/query/limit']);
    final body = [for (final issue in (res.data! as Map)['issues'] as List) (issue as Map)['code']];
    expect([for (final issue in res.issues!) issue.code], body);
  });

  test('an internal issue is cadence.internal, as the client sees it', () async {
    final res = await send(MkRequest.get('/products/prd_500'));
    expect(res.status, 500);
    expect([for (final issue in res.issues!) issue.code], ['cadence.internal']);
    final full = res.trace.steps.whereType<NodeVisited>().last.issues!;
    expect(full.single.code, 'cadence.contract_violation');
  });

  test('a stream body is read one time, and a body with no codec gives a Fail in decoded', () async {
    final res = await send(MkRequest.get('/products/prd_raw'));
    expect(utf8.decode(res.bytes), 'a,b');
    expect(res.data, isNull);
    expect(res.decoded.issuesOrNull!.single.code, 'cadence.unsupported_media_type');
  });

  test('an empty body decodes as null', () async {
    final res = await MkResponse.read(
      Handled(
        const RawResponse(status: 204),
        (await app.handle(MkRequest.get('/products/prd_1').toRaw().valueOrNull!)).trace,
      ),
    );
    expect(
      (res.decoded.valueOrNull, res.contentType, res.toString()),
      (null, null, 'MkResponse(204, no content type, 0 bytes)'),
    );
  });
}
