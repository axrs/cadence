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
    final found = _roundTrip(contract, sample, equals, codecs);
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

List<String> _roundTrip<T>(Contract<T> contract, T sample, bool Function(T, T)? equals, List<Codec> codecs) {
  final Object? data;
  switch (contract.encode(sample)) {
    case Fail(:final issues):
      return ['does not encode: ${_codes(issues)}'];
    case Pass(:final value):
      data = value;
  }
  final T parsed;
  switch (contract.parse(data)) {
    case Fail(:final issues):
      return ['its Data does not parse: ${_codes(issues)}'];
    case Pass(:final value):
      parsed = value;
  }
  final problems = <String>[];
  switch (Checked.guard(() => contract.toData(parsed))) {
    case Fail(:final issues):
      problems.add('the parsed value does not encode: ${_codes(issues)}');
    case Pass(:final value) when !Data.equals(value, data):
      problems.add('the Data changed: ${Data.debug(data)} became ${Data.debug(value)}');
    case Pass():
  }
  if (equals != null && !equals(parsed, sample)) problems.add('the parsed value is not equal to the sample: $parsed');
  for (final codec in codecs) {
    if (_throughCodec(contract, data, codec) case final problem?) problems.add('${codec.mediaType}: $problem');
  }
  return problems;
}

/// The problem of the Data of a sample that goes through the bytes of [codec], or `null` if there is none.
String? _throughCodec<T>(Contract<T> contract, Object? data, Codec codec) {
  final Uint8List bytes;
  switch (codec.encode(data)) {
    case Fail(:final issues):
      return 'does not encode: ${_codes(issues)}';
    case Pass(value: EncodedBody(bytes: final encoded?)):
      bytes = Uint8List.fromList(encoded);
    case Pass():
      return 'gave a stream, not bytes';
  }
  final Object? decoded;
  switch (codec.decode(bytes)) {
    case Fail(:final issues):
      return 'does not decode its own bytes: ${_codes(issues)}';
    case Pass(:final value):
      decoded = value;
  }
  final context = ParseContext(coercion: Coercion.forSource(IssueSource.body, textBody: codec.textOnly));
  return switch (contract.parse(decoded, context: context)) {
    Fail(:final issues) => 'the decoded Data does not parse: ${_codes(issues)}',
    Pass(:final value) => switch (Checked.guard(() => contract.toData(value))) {
      Pass(value: final again) when Data.equals(again, data) => null,
      Pass(value: final again) => 'the Data changed: ${Data.debug(data)} became ${Data.debug(again)}',
      Fail(:final issues) => 'the parsed value does not encode: ${_codes(issues)}',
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
