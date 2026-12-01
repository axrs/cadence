/// The tests of contracts: the round trip of samples, and one test for each codec.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart' show fail;
import 'package:test_api/scaffolding.dart' show group;

import 'arbitrary.dart';

/// Checks that each of the [samples] goes through the [contract] and comes back the same.
///
/// For each sample, the check does these steps:
///
/// 1. Make the Data with `contract.encode`. The Data must parse with the schema.
/// 2. Parse the Data, and make the Data of the result again. The two Data values must be equal.
/// 3. If you give [equals], the parsed value and the sample must be equal by [equals].
/// 4. For each of the [codecs], encode the Data to bytes, decode the bytes, and parse the result with the
///    coercion of a request body. The Data of the result must be equal to the Data of step 1.
///
/// The default [codecs] is JSON only. Give an empty list to check the Data only.
///
/// If [arbitrary] is more than 0, the check also makes that number of samples with `contract.arbitrary`. The
/// [seed] makes the samples the same on each run.
///
/// The check does not stop at the first sample that fails. If one or more samples fail, the test fails, and the
/// message lists each problem. If there is no sample, the test fails.
void expectRoundTrip<T>(
  Contract<T> contract,
  List<T> samples, {
  bool Function(T parsed, T sample)? equals,
  List<Codec> codecs = const [JsonCodec()],
  int arbitrary = 0,
  int seed = 0,
}) {
  if (arbitrary > 0) {
    final random = Random(seed);
    final generator = contract.arbitrary;
    samples = [...samples, for (var i = 0; i < arbitrary; i++) generator(random, i % 50 + 1).value];
  }
  if (samples.isEmpty) fail('expectRoundTrip(${contract.name}) has no samples. Give one sample or more.');
  final problems = <String>[];
  var failed = 0;
  for (final (index, sample) in samples.indexed) {
    final found = _roundTrip(contract, codecs, sample, equals: equals);
    if (found.isNotEmpty) failed++;
    problems.addAll([for (final problem in found) 'sample $index ($sample): $problem']);
  }
  if (problems.isNotEmpty) {
    fail(
      'expectRoundTrip(${contract.name}): ${problems.length} problem(s) in $failed of ${samples.length} sample(s):\n'
      '${problems.map((problem) => '  - $problem').join('\n')}',
    );
  }
}

List<String> _roundTrip<T>(Contract<T> contract, List<Codec> codecs, T sample, {required bool Function(T, T)? equals}) {
  switch (contract.encode(sample)) {
    case Fail(:final issues):
      return ['does not encode: ${_codes(issues)}'];
    case Pass(value: final data):
      return switch (contract.parse(data)) {
        Fail(:final issues) => ['its Data does not parse: ${_codes(issues)}'],
        Pass(value: final parsed) => _parsedProblems(contract, codecs, (
          sample: sample,
          data: data,
          parsed: parsed,
        ), equals: equals),
      };
  }
}

/// Gives the problems of a sample that encodes and parses: the [values] of the sample, its Data and the parsed value.
///
/// The parsed value must encode to the same Data, and be equal to the sample. The Data must go through each codec of
/// [codecs].
List<String> _parsedProblems<T>(
  Contract<T> contract,
  List<Codec> codecs,
  ({T sample, Object? data, T parsed}) values, {
  required bool Function(T, T)? equals,
}) {
  final (:sample, :data, :parsed) = values;
  return [
    ?_encodeAgain(contract, data, parsed),
    if (equals != null && !equals(parsed, sample)) 'the parsed value is not equal to the sample: $parsed',
    for (final codec in codecs)
      if (_throughCodec(contract, data, codec) case final problem?) '${codec.mediaType}: $problem',
  ];
}

/// Gives the problem if the [parsed] value does not encode to the [data], or `null` if there is none.
String? _encodeAgain<T>(Contract<T> contract, Object? data, T parsed) => switch (contract.encode(parsed)) {
  Pass(value: final again) when Data.equals(again, data) => null,
  Pass(value: final again) => 'the Data changed: ${Data.debug(data)} became ${Data.debug(again)}',
  Fail(:final issues) => 'the parsed value does not encode: ${_codes(issues)}',
};

/// The problem of the Data of a sample that goes through the bytes of [codec], or `null` if there is none.
String? _throughCodec<T>(Contract<T> contract, Object? data, Codec codec) => switch (codec.encode(data)) {
  Fail(:final issues) => 'does not encode: ${_codes(issues)}',
  Pass(value: EncodedBody(bytes: final encoded?)) => _decodedProblem(contract, codec, (
    data: data,
    bytes: Uint8List.fromList(encoded),
  )),
  Pass() => 'gave a stream, not bytes',
};

/// Gives the problem of the [encoded] bytes of the Data through the [codec], or `null` if there is none.
///
/// The bytes must decode, the decoded Data must parse, and the parsed value must encode to the Data.
String? _decodedProblem<T>(Contract<T> contract, Codec codec, ({Object? data, Uint8List bytes}) encoded) {
  final context = ParseContext(coercion: Coercion.forSource(.body, textBody: codec.textOnly));
  return switch (codec.decode(encoded.bytes)) {
    Fail(:final issues) => 'does not decode its own bytes: ${_codes(issues)}',
    Pass(value: final decoded) => switch (contract.parse(decoded, context: context)) {
      Fail(:final issues) => 'the decoded Data does not parse: ${_codes(issues)}',
      Pass(:final value) => _encodeAgain(contract, encoded.data, value),
    },
  };
}

String _codes(Issues issues) => [
  for (final issue in issues)
    [
      issue.code,
      if (issue.pointer case final pointer?) ' at $pointer',
      if (issue.causes case final causes?) ' (${_codes(causes)})',
    ].join(),
].join(', ');

/// Runs [body] one time for each of the [mediaTypes], in a group with the name of the media type.
///
/// Use it to check that each codec gives the same Data. Compare the Data with `hasData`, not the bytes.
///
/// ```dart
/// forEachCodec(['application/json', 'application/cbor'], (accept) {
///   test('200 with the public contract', () async {
///     final res = await app.send(MkRequest.get('/products/prd_1').accept(accept));
///     expect(res, hasData(containsPair('id', 'prd_1')));
///   });
/// });
/// ```
void forEachCodec(List<String> mediaTypes, void Function(String mediaType) body) {
  if (mediaTypes.isEmpty) fail('forEachCodec has no media types. Give one media type or more.');
  for (final mediaType in mediaTypes) {
    group(mediaType, () => body(mediaType));
  }
}
