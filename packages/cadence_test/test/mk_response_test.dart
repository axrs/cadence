import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/products_app.dart';

void main() {
  test('a 200 has the status, the headers and the media type', () async {
    final res = await send(MkRequest.get('/products/prd_1'));
    expect(res.status, 200);
    expect(res.headers.first('x-request-id'), 'req_test');
    expect(res.contentType?.essence, 'application/json');
  });

  test('a 200 has the decoded Data, no issues, and the trace', () async {
    final res = await send(MkRequest.get('/products/prd_1'));
    expect(res.data, {'id': 'prd_1', 'name': 'Lamp'});
    expect(res.issues, isNull);
    expect(res.trace.terminalNode, Node.toContent);
  });

  test('text gives the body as UTF-8', () async {
    expect((await send(MkRequest.get('/products/prd_raw'))).text, 'a,b');
    expect((await send(MkRequest.get('/products/prd_1'))).text, '{"id":"prd_1","name":"Lamp"}');
  });

  test('toString shows the start of a problem body, and only the size of another body', () async {
    final problem = await send(MkRequest.get('/products/prd_404'));
    expect(
      '$problem',
      allOf(
        startsWith('MkResponse(404, application/problem+json, ${problem.bytes.length} bytes): {'),
        contains('"status":404'),
      ),
    );
    expect('$problem'.length, lessThan(300));
    expect('$problem', isNot(contains('\n')));
    final found = await send(MkRequest.get('/products/prd_1'));
    expect('$found', 'MkResponse(200, application/json, ${found.bytes.length} bytes)');
  });

  test('as parses the Data with the public contract', () async {
    final res = await send(MkRequest.get('/products/prd_1'));
    final product = res.as(Product.contract).valueOrNull!;
    expect((product.id, product.name), ('prd_1', 'Lamp'));
  });

  test('a 404 problem has its Data', () async {
    final res = await send(MkRequest.get('/products/prd_404'));
    expect((res.status, res.contentType?.essence), (404, 'application/problem+json'));
    expect((res.data! as Map)['status'], 404);
    expect(res.as(Product.contract).isFail, isTrue);
  });

  test('a 404 problem has the typed issues of the node that ended the request', () async {
    final issue = (await send(MkRequest.get('/products/prd_404'))).issues!.single;
    expect(issue.kind, isA<NotFound>());
    expect((issue.kind as NotFound).id, 'prd_404');
  });

  test('a 422 has every issue, and the issues agree with the problem body', () async {
    final res = await send(MkRequest.get('/products/nope?limit=99'));
    expect(res.status, 422);
    expect(res.issues!.map((issue) => issue.pointer), ['/path/id', '/query/limit']);
    final body = ((res.data! as Map)['issues'] as List).map((issue) => (issue as Map)['code']);
    expect(res.issues!.map((issue) => issue.code), body);
  });

  test('an internal issue is cadence.internal, as the client sees it', () async {
    final res = await send(MkRequest.get('/products/prd_500'));
    expect(res.status, 500);
    expect(res.issues!.map((issue) => issue.code), ['cadence.internal']);
    final full = res.trace.steps.whereType<NodeVisited>().last.issues!;
    expect(full.single.code, 'cadence.contract_violation');
  });

  test('allHeaders adds the headers of the body, as a client gets them', () async {
    final res = await send(MkRequest.get('/products/prd_1'));
    expect(res.headers.contains('content-type'), isFalse);
    expect(res.headers['x-request-id'], 'req_test');
    expect(res.allHeaders['x-request-id'], 'req_test');
    expect(res.allHeaders['content-type'], startsWith('application/json'));
    expect(res.allHeaders['content-length'], '${res.bytes.length}');
  });

  test('expectPass gives the value of a Pass, and fails the test with each issue of a Fail', () {
    expect(expectPass(const Pass(3)), 3);
    final failed = Fail<int>(Issues.of(Issue(const Required(), at: IssuePath.body / 'name')));
    expect(
      () => expectPass(failed, reason: 'the build'),
      throwsA(
        isA<TestFailure>().having(
          (failure) => failure.message,
          'message',
          allOf(contains('Expected a Pass (the build)'), contains('cadence.required at /body/name')),
        ),
      ),
    );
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
