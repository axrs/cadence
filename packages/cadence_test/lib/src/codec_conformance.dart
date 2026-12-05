/// The conformance suite of the codecs.
library;

import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, test;

/// A codec in a conformance test.
final class CodecUnderTest {
  /// Makes the test of [codec]. The [limitedTo] function makes the same codec with a different `maxNodes`.
  ///
  /// The [decodedAs] function gives the Data that a decode gives after an encode of a value. The default is the
  /// same value. For a codec that gives only texts, it gives each scalar as its text.
  ///
  /// The [keysLimitedTo] function makes the same codec with a different `maxKeysPerObject`. If it is `null`, the
  /// suite does not check the limit of the keys.
  const CodecUnderTest(this.codec, {required this.limitedTo, this.keysLimitedTo, this.decodedAs = _same});

  /// The codec with its default limits.
  final Codec codec;

  /// Makes the same codec with the limit `maxNodes`.
  final Codec Function(int maxNodes) limitedTo;

  /// Makes the same codec with the limit `maxKeysPerObject`, or `null`.
  final Codec Function(int maxKeysPerObject)? keysLimitedTo;

  /// Gives the Data that a decode of the encoded value gives.
  final Object? Function(Object? data) decodedAs;

  static Object? _same(Object? data) => data;
}

/// Runs the conformance suite on a codec.
///
/// Each codec must pass the suite. It checks these points:
///
/// - A problem response has the problem type of the codec, and the Data of the JSON problem.
/// - Each plain Data value comes back after an encode and a decode.
/// - A body with more values than `maxNodes` gives `TooLarge`, with `Codec.defaultMaxNodes` as the default.
/// - A map with more keys than `maxKeysPerObject` gives `TooLarge`, with `Codec.defaultMaxKeysPerObject` as the
///   default. The suite checks this only if `keysLimitedTo` has a value.
/// - Lists to the depth `Codec.maxDepth` decode, and one more level gives `Malformed`.
/// - A value that is not Data gives an internal issue with its pointer, and not its value.
///
/// The format of the bytes is not in the suite. The test of each codec checks it.
///
/// ```dart
/// runCodecConformance('CborCodec', CodecUnderTest(const CborCodec(), limitedTo: (n) => CborCodec(maxNodes: n)));
/// ```
void runCodecConformance(String name, CodecUnderTest underTest) {
  group('$name codec conformance', () {
    _problemTests(underTest);
    _dataTests(underTest);
    _nodeTests(underTest);
    if (underTest.keysLimitedTo case final keysLimitedTo?) _keyTests(underTest.codec, keysLimitedTo);
    _depthTests(underTest.codec);
  });
}

/// Checks the problem response of a request that the app rejects.
void _problemTests(CodecUnderTest underTest) {
  final codec = underTest.codec;
  final app = _appWith(codec);

  test('a rejected request gives a problem in the problem type of the codec', () async {
    final res = await _rejected(app, '${codec.mediaType}');

    expect((res.status, res.body.contentType), (422, '${codec.problemType}'));
  });

  test('Accept with the problem type also chooses the codec for a problem', () async {
    expect((await _rejected(app, '${codec.problemType}')).body.contentType, '${codec.problemType}');
  });

  test('the problem decodes to the Data of the JSON problem', () async {
    final json = const JsonCodec().decode(_bytes(await _rejected(app, 'application/json'))).valueOrNull;

    final problem = codec.decode(_bytes(await _rejected(app, '${codec.mediaType}'))).valueOrNull;

    expect(Data.equals(problem, underTest.decodedAs(json)), isTrue, reason: '${problem ?? 'null'}');
  });
}

/// Checks the encode and the decode of Data.
void _dataTests(CodecUnderTest underTest) {
  final codec = underTest.codec;

  test('each plain Data value comes back after encode and decode', () {
    final back = codec.decode(_encoded(codec, _plain)).valueOrNull;

    expect(Data.equals(back, underTest.decodedAs(_plain)), isTrue, reason: '${back ?? 'null'}');
  });

  test('a value that is not Data gives an internal issue with its pointer, and not its value', () {
    final issue = codec.encode(_notData).issuesOrNull?.singleOrNull;

    expect(issue?.kind, isA<Unexpected>().having((k) => '${k.error}', 'error', _pointerAndType));
  });
}

/// A map with a value that is not Data at the pointer `/a/0`.
final _notData = {
  'a': [Object()],
};

/// The text of the error has the pointer and the type of the value.
final _pointerAndType = allOf(contains('"/a/0"'), contains('Object'));

/// Checks the limit `maxNodes`.
void _nodeTests(CodecUnderTest underTest) {
  final codec = underTest.codec;

  test('a body with maxNodes values decodes', () {
    expect(underTest.limitedTo(10).decode(_encoded(codec, List.filled(9, ''))).valueOrNull, hasLength(9));
  });

  test('a body with more values than maxNodes gives TooLarge with the limit', () {
    final issue = underTest.limitedTo(10).decode(_encoded(codec, List.filled(10, ''))).issuesOrNull?.singleOrNull;

    expect((issue?.code, issue?.params['limit']), ('cadence.too_large', 10));
  });

  test('the default of maxNodes is Codec.defaultMaxNodes', () {
    final wide = _encoded(codec, List.filled(Codec.defaultMaxNodes, ''));

    expect(codec.decode(wide).issuesOrNull?.singleOrNull?.code, 'cadence.too_large');
  });
}

/// Checks the limit `maxKeysPerObject` of the [codec]. The [limitedTo] function makes the codec with a limit.
void _keyTests(Codec codec, Codec Function(int maxKeysPerObject) limitedTo) {
  test('a map with maxKeysPerObject keys decodes', () {
    expect(limitedTo(10).decode(_encoded(codec, _keys(10))).valueOrNull, hasLength(10));
  });

  test('a map with more keys than maxKeysPerObject gives TooLarge with the limit', () {
    final issue = limitedTo(10).decode(_encoded(codec, {'outer': _keys(11)})).issuesOrNull?.singleOrNull;

    expect((issue?.code, issue?.params['limit'], issue?.params['measure']), ('cadence.too_large', 10, 'items'));
  });

  test('the default of maxKeysPerObject is Codec.defaultMaxKeysPerObject', () {
    final most = _encoded(codec, _keys(Codec.defaultMaxKeysPerObject));
    final over = _encoded(codec, _keys(Codec.defaultMaxKeysPerObject + 1));

    expect(
      (codec.decode(most).isPass, codec.decode(over).issuesOrNull?.singleOrNull?.code),
      (true, 'cadence.too_large'),
    );
  });
}

/// A map of [count] different keys, each with an empty text.
Map<String, Object?> _keys(int count) => {for (var i = 0; i < count; i++) 'k$i': ''};

/// Checks the limit `Codec.maxDepth`.
void _depthTests(Codec codec) {
  test('lists to the depth Codec.maxDepth decode', () {
    expect(codec.decode(_encoded(codec, _nested(Codec.maxDepth))).isPass, isTrue);
  });

  test('lists deeper than Codec.maxDepth give Malformed', () {
    final issue = codec.decode(_encoded(codec, _nested(Codec.maxDepth + 1))).issuesOrNull?.singleOrNull;

    expect(issue?.kind, isA<Malformed>());
  });
}

/// A value with each plain scalar, a list and a map. Each codec keeps these values.
const _plain = <String, Object?>{
  'count': 3,
  'ratio': 0.25,
  'on': false,
  'note': null,
  'tags': ['a', 'b'],
  'name': 'Mug & co <1>',
  'nested': {'id': 'prd_1'},
};

Object? _nested(int depth) => depth == 0 ? 1 : [_nested(depth - 1)];

Uint8List _encoded(Codec codec, Object? data) => .fromList(codec.encode(data).valueOrNull?.bytes ?? const []);

Uint8List _bytes(RawResponse res) => .fromList(res.body.bytes ?? const []);

/// An app with one endpoint, which rejects each request with two issues, and the JSON codec as the fallback.
App<String, String> _appWith(Codec codec) => App.build<String, String>(
  routes: [
    Route<String, String>.of(
      const Endpoint(
        name: 'GetReport',
        method: .get,
        path: '/reports/:id',
        incoming: RequestContract(name: 'Incoming', read: _readNothing),
        authentication: .none,
        responses: {},
      ),
      (deps) => const _RejectHandler(),
    ),
  ],
  root: 'root',
  codecs: CodecRegistry([const JsonCodec(), codec], fallback: const JsonCodec()),
).valueOrNull!;

Checked<String> _readNothing(RequestReader r) => r.build(() => '');

/// An action handler that rejects each request with two issues.
final class _RejectHandler extends ActionHandler<String> {
  const _RejectHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.reject(
    Issues.of(
      Issue(const Required(), at: IssuePath.body / 'name'),
      rest: [
        Issue(
          const TypeMismatch(expected: .integer, received: .string),
          at: IssuePath.body / 'count',
        ),
      ],
    ),
  );
}

Future<RawResponse> _rejected(App<String, String> app, String accept) async => (await app.handle(
  RawRequest(
    method: .get,
    uri: Uri.parse('/reports/rpt_1'),
    headers: const Headers.empty().add('accept', accept),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
  ),
)).response;
