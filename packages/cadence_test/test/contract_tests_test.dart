import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A note with a title, a time and an optional count.
final class Note {
  const Note(this.title, this.at, [this.count]);
  final String title;
  final DateTime at;
  final int? count;

  static const contract = Contract<Note>(name: 'Note', schema: ObjectRule(_read), toData: _toData);

  static Checked<Note> _read(ObjectReader f) {
    final title = f.required('title', const TextRule(trim: true, maxLength: 10));
    final at = f.required('at', const Timestamp());
    final count = f.optional('count', const Integer(min: 0));
    return f.build(() => Note(title.value, at.value, count.value));
  }

  static Object? _toData(Note n) => {'title': n.title, 'at': DataTimestamp(n.at), 'count': ?n.count};

  @override
  String toString() => 'Note($title)';
}

/// A blob of bytes.
/// A JSON codec that changes the title of each object that it decodes. It does not keep the Data.
final class LossyCodec implements Codec {
  const LossyCodec();
  static const _json = JsonCodec();

  @override
  MediaType get mediaType => _json.mediaType;
  @override
  Set<MediaType> get accepts => _json.accepts;
  @override
  MediaType get problemType => _json.problemType;
  @override
  bool get canDecode => true;
  @override
  bool get canEncode => true;
  @override
  bool get textOnly => _json.textOnly;
  @override
  Checked<EncodedBody> encode(Object? data) => _json.encode(data);
  @override
  Checked<Object?> decode(Uint8List bytes, {String? charset, Map<String, String> parameters = const {}}) => _json
      .decode(bytes, charset: charset)
      .map((data) => data is Map<String, Object?> ? {...data, 'title': 'changed'} : data);
}

/// The message of the failure of [body].
String failure(void Function() body) {
  try {
    body();
  } on TestFailure catch (failure) {
    return failure.message ?? '';
  }
  fail('the body did not fail the test');
}

final at = DateTime.utc(2026, 12, 7, 10);

final forEachCodecCalls = <String>[];

void main() {
  group('expectRoundTrip', () {
    test('passes for samples that go through the Data and JSON and come back the same', () {
      expectRoundTrip(Note.contract, [Note('a', at), Note('b', at, 3)]);
    });

    test('lists every sample that fails, not only the first', () {
      final message = failure(
        () => expectRoundTrip(Note.contract, [
          Note('ok', at),
          Note('much too long', at),
          Note(' padded ', at),
          Note('neg', at, -1),
        ]),
      );
      expect(message, contains('expectRoundTrip(Note): 4 problem(s) in 3 of 4 sample(s)'));
      expect(message, contains('sample 1 (Note(much too long)): does not encode: cadence.contract_violation'));
      expect(message, contains('cadence.too_large at /body/title'));
      expect(message, contains('sample 2 (Note( padded )): the Data changed'));
      expect(message, contains('sample 2 (Note( padded )): application/json: the Data changed'));
      expect(message, contains('sample 3 (Note(neg)): does not encode'));
      expect(message, isNot(contains('sample 0')));
    });

    test('equals compares the parsed value with the sample', () {
      expectRoundTrip(Note.contract, [Note('a', at)], equals: (p, s) => p.title == s.title && p.at == s.at);
      final message = failure(() => expectRoundTrip(Note.contract, [Note('a', at)], equals: (_, _) => false));
      expect(message, contains('the parsed value is not equal to the sample'));
    });

    test('the codec step finds Data that a codec does not keep', () {
      final sample = Note('a', at);
      expectRoundTrip(Note.contract, [sample], codecs: const []);
      final message = failure(() => expectRoundTrip(Note.contract, [sample], codecs: const [LossyCodec()]));
      expect(message, contains('sample 0 (Note(a)): application/json: the Data changed'));
      expect(message, contains('"title": "changed"'));
    });

    test('arbitrary adds samples from contract.arbitrary, the same on each run', () {
      expectRoundTrip(Note.contract, const <Note>[], arbitrary: 100);
      final message = failure(
        () => expectRoundTrip(Note.contract, [Note('a', at)], arbitrary: 5, seed: 3, codecs: const [LossyCodec()]),
      );
      expect(message, contains('in 6 of 6 sample(s)'));
      expect(message, contains('sample 5 ('));
      expect(
        message,
        failure(
          () => expectRoundTrip(Note.contract, [Note('a', at)], arbitrary: 5, seed: 3, codecs: const [LossyCodec()]),
        ),
      );
    });

    test('no samples fails the test', () {
      expect(failure(() => expectRoundTrip(Note.contract, const [])), contains('has no samples'));
    });
  });

  group('forEachCodec', () {
    forEachCodec(['application/json', 'application/cbor'], (mediaType) {
      forEachCodecCalls.add(mediaType);
      test('runs in the group of its media type', () {
        expect(mediaType, anyOf('application/json', 'application/cbor'));
      });
    });

    test('runs the body one time for each media type, in sequence', () {
      expect(forEachCodecCalls, ['application/json', 'application/cbor']);
    });
  });
}
