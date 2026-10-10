import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart' as contract;
import 'package:cadence_treble/cadence_treble.dart';
import 'package:test/test.dart';
import 'package:treble/treble.dart' as treble;

void main() {
  group('Headers', () {
    test('keep the names, the values and the sequence in both directions', () {
      final headers = const cadence.Headers.empty()
          .add('Accept', 'application/json')
          .add('X-Trace', 'a')
          .add('accept', 'text/plain')
          .add('x-trace', 'b');
      final converted = headers.toTreble();
      expect(
        [for (final entry in converted.entries) (entry.key, entry.value)],
        [for (final entry in headers.entries) (entry.key, entry.value)],
      );
      expect(converted.values('ACCEPT'), ['application/json', 'text/plain']);
      expect(converted.toMap(), headers.toMap());
      expect(converted.toCadence(), headers);
      expect(const treble.Headers.empty().toCadence(), const cadence.Headers.empty());
    });
  });

  group('HttpMethod', () {
    test('keeps the name, also for a method that treble has no constant for', () {
      for (final method in [
        contract.HttpMethod.get,
        contract.HttpMethod.post,
        contract.HttpMethod.put,
        contract.HttpMethod.patch,
        contract.HttpMethod.delete,
        contract.HttpMethod.head,
        contract.HttpMethod.options,
        contract.HttpMethod.trace,
        contract.HttpMethod.connect,
        contract.HttpMethod.query,
        const contract.HttpMethod('PURGE'),
      ]) {
        expect(method.toTreble().value, method.value);
        expect(method.toTreble().toCadence(), method);
      }
      expect(contract.HttpMethod.get.toTreble(), treble.HttpMethod.get);
      expect(treble.HttpMethod.patch.toCadence(), contract.HttpMethod.patch);
    });
  });

  group('StatusClass', () {
    test('each value has a value with the same name and range', () {
      for (final value in cadence.StatusClass.values) {
        expect(value.toTreble().name, value.name);
        expect(value.toTreble().toCadence(), value);
      }
      for (final status in [0, 99, 100, 204, 302, 404, 503, 600]) {
        expect(cadence.StatusClass.of(status).toTreble(), treble.StatusClass.of(status));
      }
    });
  });

  group('EncodedBody', () {
    test('bytes keep the list, the headers and the length', () {
      final bytes = [1, 2, 3];
      const type = 'application/x-www-form-urlencoded';
      final body = cadence.EncodedBody.bytes(bytes, contentType: type, contentEncoding: 'gzip', fixesMediaType: true);
      final converted = body.toTreble();
      expect(converted.bytes, same(bytes));
      expect(converted.stream, isNull);
      expect(
        (converted.contentType, converted.contentEncoding, converted.fixesMediaType, converted.length),
        (type, 'gzip', true, 3),
      );
      expect(converted.contentTypeFor('application/json'), body.contentTypeFor('application/json'));
      final back = converted.toCadence();
      expect(back.bytes, same(bytes));
      expect((back.contentType, back.contentEncoding, back.fixesMediaType), (type, 'gzip', true));
    });

    test('a stream keeps the stream and the length', () async {
      final stream = Stream.value([4, 5]);
      final body = cadence.EncodedBody.stream(stream, contentType: 'application/cbor', length: 2);
      final converted = body.toTreble();
      expect(converted.stream, same(stream));
      expect((converted.bytes, converted.length), (null, 2));
      final back = converted.toCadence();
      expect(back.stream, same(stream));
      expect((back.length, back.contentType), (2, 'application/cbor'));
      expect(await back.stream!.toList(), [
        [4, 5],
      ]);
      expect(cadence.EncodedBody.stream(stream).toTreble().length, isNull);
    });
  });
}
