import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/guides/downloads.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  // #docregion test
  final app = MkApp<String>(
    routes: reportRoutes<String>({'rpt_1': (csv: 'day,total\r\n2026-12-01,42\r\n', version: 3)}),
    dependencies: 'no dependencies',
    work: const UnitOfWork.none(reason: 'the reports are in memory'),
  );

  test('a range gives 206 with Content-Range', () async {
    final part = await app.send(MkRequest.get('/reports/rpt_1').header('range', 'bytes=0-8'));
    expect((part.status, part.headers['content-range']), (206, 'bytes 0-8/26'));
    expect(utf8.decode(part.bytes), 'day,total');
  });

  test('an old If-Range gives the whole report', () async {
    final request = MkRequest.get('/reports/rpt_1').header('range', 'bytes=0-8').header('if-range', '"rpt_1-2"');
    final whole = await app.send(request);
    expect((whole.status, whole.bytes.length), (200, 26));
  });

  test('two ranges give the parts of multipart/byteranges', () async {
    final parts = await app.send(MkRequest.get('/reports/rpt_1').header('range', 'bytes=0-2,-4'));
    expect(parts.status, 206);
    expect(parts.response.body.contentType, startsWith('multipart/byteranges; boundary='));
    expect(
      utf8.decode(parts.bytes),
      allOf(contains('Content-Range: bytes 0-2/26'), contains('Content-Range: bytes 22-25/26')),
    );
  });

  test('a range after the end gives 416', () async {
    final out = await app.send(MkRequest.get('/reports/rpt_1').header('range', 'bytes=99-'));
    expect((out.status, out.headers['content-range']), (416, 'bytes */26'));
  });
  // #enddocregion test

  test('a file of a source reads only the range', () async {
    final files = InMemoryFileSource.text({'big.bin': '0123456789'});
    final reply = await sendFile(files, 'big.bin');
    expect(reply, isA<Respond>());
    final payload = (reply as Respond).payload as RawPayload;
    final part = await payload.readRange!(const ByteRange(2, 4));
    expect(utf8.decode([for (final chunk in await part.valueOrNull!.toList()) ...chunk]), '234');
  });
}
