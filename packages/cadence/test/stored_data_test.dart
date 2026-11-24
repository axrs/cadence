import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  group('StoredData', () {
    test('toJson gives a timestamp as text, the same as in a JSON response', () {
      final stored = StoredData.toJson({'at': DataTimestamp(DateTime.utc(2026, 12, 13, 9))});

      expect(stored.valueOrNull, {'at': '2026-12-13T09:00:00.000Z'});
    });

    test('toJson gives null for no data', () {
      expect(StoredData.toJson(null).valueOrNull, isNull);
      expect(StoredData.toJson(null), isA<Pass<Object?>>());
    });

    test('toJson fails for a value that is not Data', () {
      expect(StoredData.toJson(Object()), isA<Fail<Object?>>());
    });

    test('toText gives JSON text', () {
      expect(
        StoredData.toText({
          'a': 1,
          'b': [true],
        }).valueOrNull,
        '{"a":1,"b":[true]}',
      );
    });

    test('toText fails for a value that is not Data', () {
      expect(StoredData.toText(Object()), isA<Fail<String>>());
    });

    test('fromText reads the text that toText gave', () {
      expect(StoredData.fromText('{"a":1,"b":[true]}'), {
        'a': 1,
        'b': [true],
      });
    });

    test('fromText gives null for a value that is not a string', () {
      expect(StoredData.fromText(null), isNull);
      expect(StoredData.fromText(42), isNull);
    });

    test('fromText gives null for text that is not JSON', () {
      expect(StoredData.fromText('{not json'), isNull);
    });
  });

  group('StoredResponse headers', () {
    test('headersToJson gives one pair for each value', () {
      final headers = const Headers.empty().add('etag', '"v1"').add('link', '</a>').add('link', '</b>');

      expect(StoredResponse.headersToJson(headers), [
        ['etag', '"v1"'],
        ['link', '</a>'],
        ['link', '</b>'],
      ]);
    });

    test('headersFromJson reads the pairs that headersToJson gave', () {
      final headers = const Headers.empty().add('location', '/notes/1').add('link', '</a>').add('link', '</b>');

      final read = StoredResponse.headersFromJson(StoredResponse.headersToJson(headers));

      expect(read.toMap(), headers.toMap());
    });

    test('headersFromJson ignores a pair that is not two strings', () {
      final read = StoredResponse.headersFromJson([
        ['etag', '"v1"'],
        ['status', 200],
        ['only'],
        'text',
        null,
      ]);

      expect(read.toMap(), {
        'etag': ['"v1"'],
      });
    });

    test('headersFromJson gives no headers for a value that is not a list', () {
      expect(StoredResponse.headersFromJson(null).toMap(), isEmpty);
      expect(StoredResponse.headersFromJson({'etag': '"v1"'}).toMap(), isEmpty);
    });
  });

  group('IdempotencyClaim.ofStored', () {
    const response = StoredResponse(status: 201, data: {'id': 'nte_1'}, contract: 'Note');

    test('another fingerprint gives KeyReused', () {
      final claim = IdempotencyClaim.ofStored(fingerprint: 'a', storedFingerprint: 'b', response: response);

      expect(claim, isA<KeyReused>());
    });

    test('no stored fingerprint gives KeyReused', () {
      final claim = IdempotencyClaim.ofStored(fingerprint: 'a', storedFingerprint: null, response: null);

      expect(claim, isA<KeyReused>());
    });

    test('the same fingerprint with no response gives InProgress', () {
      final claim = IdempotencyClaim.ofStored(fingerprint: 'a', storedFingerprint: 'a', response: null);

      expect(claim, isA<InProgress>());
    });

    test('the same fingerprint with a response gives a Replay of it', () {
      final claim = IdempotencyClaim.ofStored(fingerprint: 'a', storedFingerprint: 'a', response: response);

      expect(claim, isA<Replay>().having((replay) => replay.response, 'response', same(response)));
    });
  });
}
