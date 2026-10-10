/// The parity suite: the shared types of cadence and treble must agree.
///
/// Run it against the latest published versions of both packages. If treble changes a shared member, this suite
/// fails, or this file does not compile.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart' as cadence_test;
import 'package:cadence_treble/cadence_treble.dart';
import 'package:test/test.dart';
import 'package:treble/mock.dart' as treble_mock;
import 'package:treble/treble.dart' as treble;

/// Applies the same random operations to both kinds of headers.
final class _HeaderPair {
  cadence.Headers cadenceHeaders = const cadence.Headers.empty();
  treble.Headers trebleHeaders = const treble.Headers.empty();

  static const _names = ['Accept', 'accept', 'X-Trace', 'x-trace', 'Set-Cookie', 'ETag'];

  void step(Random random) {
    final name = _names[random.nextInt(_names.length)];
    final value = 'v${random.nextInt(5)}';
    switch (random.nextInt(5)) {
      case 0:
        final map = {
          name: random.nextBool() ? value : [value, '$value-b'],
        };
        cadenceHeaders = cadence.Headers.of(map);
        trebleHeaders = treble.Headers.of(map);
      case 1:
        cadenceHeaders = cadenceHeaders.add(name, value);
        trebleHeaders = trebleHeaders.add(name, value);
      case 2:
        cadenceHeaders = cadenceHeaders.set(name, value);
        trebleHeaders = trebleHeaders.set(name, value);
      case 3:
        cadenceHeaders = cadenceHeaders.reset(name);
        trebleHeaders = trebleHeaders.reset(name);
      default:
        final other = {name: value};
        cadenceHeaders = cadenceHeaders.addAll(cadence.Headers.of(other));
        trebleHeaders = trebleHeaders.addAll(treble.Headers.of(other));
    }
  }
}

/// Plain data for the JSON parity: null, booleans, numbers, text, lists and maps.
Object? _plain(Random random, int depth) => switch (depth > 2 ? random.nextInt(5) : random.nextInt(7)) {
  0 => null,
  1 => random.nextBool(),
  2 => random.nextInt(1 << 31) - (1 << 30),
  3 => random.nextInt(10000) / 8,
  4 => String.fromCharCodes([for (var i = 0; i < random.nextInt(8); i++) 32 + random.nextInt(0x2000)]),
  5 => [for (var i = 0; i < random.nextInt(4); i++) _plain(random, depth + 1)],
  _ => {for (var i = 0; i < random.nextInt(4); i++) 'k$i': _plain(random, depth + 1)},
};

void main() {
  test('Headers: random operations give the same entries, maps, values and equality', () {
    final random = Random(10);
    for (var run = 0; run < 200; run++) {
      final pair = _HeaderPair();
      for (var i = 0; i < 12; i++) {
        pair.step(random);
        final (c, t) = (pair.cadenceHeaders, pair.trebleHeaders);
        expect([for (final e in c.entries) (e.key, e.value)], [for (final e in t.entries) (e.key, e.value)]);
        expect(c.toMap(), t.toMap());
        expect(c.isEmpty, t.isEmpty);
        for (final name in _HeaderPair._names) {
          expect(c.values(name), t.values(name));
          expect(c.first(name), t.first(name));
          expect(c.contains(name), t.contains(name));
        }
        expect(c.toTreble(), t);
        expect(t.toCadence(), c);
        expect('$c', '$t');
      }
    }
  });

  test('StatusClass.of is the same for 0 to 999', () {
    for (var status = 0; status < 1000; status++) {
      expect(cadence.StatusClass.of(status).name, treble.StatusClass.of(status).name, reason: '$status');
    }
    expect(
      [for (final value in cadence.StatusClass.values) value.name],
      [
        for (final value in treble.StatusClass.values) value.name,
      ],
    );
  });

  test('EncodedBody.contentTypeFor is the same for each header and body type', () {
    const bodyTypes = [
      null,
      'application/json',
      'application/json; charset=utf-8',
      'multipart/form-data; boundary=abc',
      'application/x-www-form-urlencoded',
    ];
    const headers = [
      null,
      'application/json',
      'Application/JSON; charset=latin1',
      'text/plain',
      'multipart/form-data; boundary=other',
      'application/x-www-form-urlencoded; charset=utf-8',
    ];
    for (final type in bodyTypes) {
      for (final fixes in [false, true]) {
        final c = cadence.EncodedBody.bytes(const [], contentType: type, fixesMediaType: fixes);
        final t = treble.EncodedBody.bytes(const [], contentType: type, fixesMediaType: fixes);
        for (final header in headers) {
          expect(c.contentTypeFor(header), t.contentTypeFor(header), reason: '$type, $fixes, $header');
        }
      }
    }
  });

  test('JSON: JsonCodec and treble.JsonBody give the same bytes for plain data', () {
    final random = Random(20);
    for (var i = 0; i < 300; i++) {
      final data = _plain(random, 0);
      final c = const cadence.JsonCodec().encode(data).valueOrNull!;
      final t = (treble.JsonBody(data).encode() as treble.Ok<treble.EncodedBody>).value;
      expect(c.bytes, t.bytes, reason: jsonEncode(data));
      expect(_essence(c.contentType), _essence(t.contentType));
    }
  });

  test('a converted value comes back the same after a round trip', () {
    final headers = cadence.Headers.of({
      'a': ['1', '2'],
      'B': '3',
    });
    expect(headers.toTreble().toCadence(), headers);
    for (final method in [HttpMethod.get, HttpMethod.query, const HttpMethod('PURGE')]) {
      expect(method.toTreble().toCadence(), method);
    }
    for (final value in cadence.StatusClass.values) {
      expect(value.toTreble().toCadence(), value);
    }
    final body = const cadence.EncodedBody.bytes(
      [1],
      contentType: 'a/b',
      contentEncoding: 'gzip',
    ).toTreble().toCadence();
    expect((body.bytes, body.contentType, body.contentEncoding), (const [1], 'a/b', 'gzip'));
  });

  group('what the bridge needs from treble', () {
    test('a response with a status of 400 or more arrives as a value, with its headers and body', () async {
      final wire = treble_mock.MkWire()
        ..next(
          treble_mock.MkAnswer(
            status: 418,
            headers: treble.Headers.of({'x-a': '1'}),
            body: utf8.encode('teapot'),
          ),
        );
      final result = await treble.Api(base: Uri.parse('https://x.test'), wire: wire).get('/');
      final response = (result as treble.Ok<treble.Response>).value;
      expect((response.status, response.headers.first('x-a'), utf8.decode(response.bytes)), (418, '1', 'teapot'));
    });

    test('retryable is true for a timeout and a connection failure, and false for a status or a decode failure', () {
      expect(const treble.TimeoutFailure('t').retryable, isTrue);
      expect(const treble.ConnectionFailure('c').retryable, isTrue);
      expect(const treble.DecodeFailure('d').retryable, isFalse);
      expect(
        treble.StatusFailure(response: treble.DefaultResponse(status: 503), expected: '<200>').retryable,
        isFalse,
      );
    });
  });

  test('mock vocabulary: MkWire and MkQueue have the same shared members', () {
    final wire = treble_mock.MkWire()..verboseLog = (_) {};
    final queue = cadence_test.MkQueue<String, int>()..verboseLog = (_) {};
    wire.next(treble_mock.MkAnswer());
    queue.next(const cadence_test.MkReply.value(1));

    final List<Object?> members = [
      wire.take(),
      queue.take(),
      wire.takeAll(answer: anything),
      queue.takeAll(answer: anything),
      wire.queries,
      queue.queries,
      wire.unused,
      queue.unused,
      wire.verifyAllUsed(),
      queue.verifyAllUsed(),
      wire.describe(),
      queue.describe(),
    ];
    wire.debugPrint(log: (_) {});
    queue.debugPrint(log: (_) {});
    expect(members, hasLength(12));
    expect((wire.unused, queue.unused), (1, 1));
    // The allAnswersUsed of cadence reads `unused` and `describe` of any object, so it works on MkWire too.
    expect(wire, isNot(cadence_test.allAnswersUsed));
    expect(treble_mock.MkWire(), cadence_test.allAnswersUsed);
  });
}

/// Gives the media type of a content type with no parameters, in lower case.
String? _essence(String? contentType) => contentType?.split(';').first.trim().toLowerCase();
