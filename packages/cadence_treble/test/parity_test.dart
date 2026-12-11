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

  /// Applies [steps] random operations, and gives both headers after each operation.
  static List<(cadence.Headers, treble.Headers)> walk(Random random, int steps) {
    final pair = _HeaderPair();
    return List.generate(steps, (_) => (pair..step(random)).both);
  }

  (cadence.Headers, treble.Headers) get both => (cadenceHeaders, trebleHeaders);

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

/// A generator of seeds for the random operations.
cadence_test.Shrinkable<int> _seed(Random random, int size) =>
    cadence_test.Shrinkable(random.nextInt(_maxSeed), () => const <cadence_test.Shrinkable<int>>[]);

const _maxSeed = 1 << 31;

/// The content types of a body for the parity of `contentTypeFor`.
const _bodyTypes = [
  null,
  'application/json',
  'application/json; charset=utf-8',
  'multipart/form-data; boundary=abc',
  'application/x-www-form-urlencoded',
];

/// The values of the content-type header for the parity of `contentTypeFor`.
const _contentHeaders = [
  null,
  'application/json',
  'Application/JSON; charset=latin1',
  'text/plain',
  'multipart/form-data; boundary=other',
  'application/x-www-form-urlencoded; charset=utf-8',
];

/// What a test can see of the cadence [headers].
List<Object?> _viewOfCadence(cadence.Headers headers) => [
  headers.entries.map((e) => (e.key, e.value)).toList(),
  headers.toMap(),
  headers.isEmpty,
  ..._HeaderPair._names.map((name) => [headers.values(name), headers.first(name), headers.contains(name)]),
  '$headers',
];

/// What a test can see of the treble [headers].
List<Object?> _viewOfTreble(treble.Headers headers) => [
  headers.entries.map((e) => (e.key, e.value)).toList(),
  headers.toMap(),
  headers.isEmpty,
  ..._HeaderPair._names.map((name) => [headers.values(name), headers.first(name), headers.contains(name)]),
  '$headers',
];

void main() {
  cadence_test.Glados(_seed, cadence_test.ExploreConfig(numRuns: 200)).test(
    'Headers: random operations give the same view of the headers',
    (
      seed,
    ) {
      final pairs = _HeaderPair.walk(Random(seed), 12);
      expect(pairs.map((pair) => _viewOfCadence(pair.$1)), pairs.map((pair) => _viewOfTreble(pair.$2)));
    },
  );

  cadence_test.Glados(_seed, cadence_test.ExploreConfig(numRuns: 50)).test(
    'Headers: random operations give headers that convert to each other',
    (
      seed,
    ) {
      final pairs = _HeaderPair.walk(Random(seed), 12);
      expect(pairs.map((pair) => pair.$1.toTreble()), pairs.map((pair) => pair.$2));
      expect(pairs.map((pair) => pair.$2.toCadence()), pairs.map((pair) => pair.$1));
    },
  );

  test('StatusClass.of is the same for 0 to 999', () {
    final statuses = List.generate(1000, (status) => status);
    expect(
      statuses.map((status) => cadence.StatusClass.of(status).name),
      statuses.map((status) => treble.StatusClass.of(status).name),
    );
  });

  test('StatusClass has the same values in both packages', () {
    expect(
      cadence.StatusClass.values.map((value) => value.name),
      treble.StatusClass.values.map((value) => value.name),
    );
  });

  for (final type in _bodyTypes) {
    for (final fixes in [false, true]) {
      test('EncodedBody.contentTypeFor of $type, with fixesMediaType $fixes, is the same for each header', () {
        final c = cadence.EncodedBody.bytes(const [], contentType: type, fixesMediaType: fixes);
        final t = treble.EncodedBody.bytes(const [], contentType: type, fixesMediaType: fixes);
        expect(_contentHeaders.map(c.contentTypeFor), _contentHeaders.map(t.contentTypeFor));
      });
    }
  }

  cadence_test.Glados(_seed, cadence_test.ExploreConfig(numRuns: 300)).test(
    'JSON: JsonCodec and treble.JsonBody give the same bytes for plain data',
    (
      seed,
    ) {
      final data = _plain(Random(seed), 0);
      final c = const cadence.JsonCodec().encode(data).valueOrNull!;
      final t = (treble.JsonBody(data).encode() as treble.Ok<treble.EncodedBody>).value;
      expect(c.bytes, t.bytes, reason: jsonEncode(data));
      expect(_essence(c.contentType), _essence(t.contentType));
    },
  );

  test('headers come back the same after a round trip', () {
    final headers = cadence.Headers.of({
      'a': ['1', '2'],
      'B': '3',
    });
    expect(headers.toTreble().toCadence(), headers);
  });

  for (final method in [HttpMethod.get, HttpMethod.query, const HttpMethod('PURGE')]) {
    test('the method ${method.value} comes back the same after a round trip', () {
      expect(method.toTreble().toCadence(), method);
    });
  }

  for (final value in cadence.StatusClass.values) {
    test('the status class ${value.name} comes back the same after a round trip', () {
      expect(value.toTreble().toCadence(), value);
    });
  }

  test('a body comes back the same after a round trip', () {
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
    final queue = cadence_test.MkQueue<String, int>(verboseLog: (_) {});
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
