import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart' as contract;
import 'package:cadence_treble/cadence_treble.dart';
import 'package:test/test.dart';
import 'package:treble/treble.dart' as treble;

void main() {
  group('Headers', () {
    final headers = const cadence.Headers.empty()
        .add('Accept', 'application/json')
        .add('X-Trace', 'a')
        .add('accept', 'text/plain')
        .add('x-trace', 'b');

    test('keep the names, the values and the sequence to treble', () {
      final converted = headers.toTreble();
      expect(
        converted.entries.map((entry) => (entry.key, entry.value)),
        headers.entries.map((entry) => (entry.key, entry.value)),
      );
      expect(converted.values('ACCEPT'), ['application/json', 'text/plain']);
      expect(converted.toMap(), headers.toMap());
    });

    test('come back the same from treble', () {
      expect(headers.toTreble().toCadence(), headers);
      expect(const treble.Headers.empty().toCadence(), const cadence.Headers.empty());
    });
  });

  group('HttpMethod', () {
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
      test('${method.value} keeps its name in both directions', () {
        expect(method.toTreble().value, method.value);
        expect(method.toTreble().toCadence(), method);
      });
    }

    test('a method with a constant gives the constant', () {
      expect(contract.HttpMethod.get.toTreble(), treble.HttpMethod.get);
      expect(treble.HttpMethod.patch.toCadence(), contract.HttpMethod.patch);
    });
  });

  group('StatusClass', () {
    for (final value in cadence.StatusClass.values) {
      test('${value.name} has a value with the same name in both directions', () {
        expect(value.toTreble().name, value.name);
        expect(value.toTreble().toCadence(), value);
      });
    }

    for (final status in [0, 99, 100, 204, 302, 404, 503, 600]) {
      test('the class of $status is the same in both packages', () {
        expect(cadence.StatusClass.of(status).toTreble(), treble.StatusClass.of(status));
      });
    }
  });

  group('EncodedBody', () {
    group('of bytes', () {
      final bytes = [1, 2, 3];
      const type = 'application/x-www-form-urlencoded';
      final body = cadence.EncodedBody.bytes(bytes, contentType: type, contentEncoding: 'gzip', fixesMediaType: true);

      test('keeps the list, the headers and the length to treble', () {
        final converted = body.toTreble();
        expect(converted.bytes, same(bytes));
        expect(converted.stream, isNull);
        expect(converted.contentType, type);
        expect((converted.contentEncoding, converted.fixesMediaType, converted.length), ('gzip', true, 3));
        expect(converted.contentTypeFor('application/json'), body.contentTypeFor('application/json'));
      });

      test('comes back with the same list and headers', () {
        final back = body.toTreble().toCadence();
        expect(back.bytes, same(bytes));
        expect((back.contentType, back.contentEncoding, back.fixesMediaType), (type, 'gzip', true));
      });
    });

    group('of a stream', () {
      final stream = Stream.value([4, 5]);
      final body = cadence.EncodedBody.stream(stream, contentType: 'application/cbor', length: 2);

      test('keeps the stream and the length to treble', () {
        final converted = body.toTreble();
        expect(converted.stream, same(stream));
        expect((converted.bytes, converted.length), (null, 2));
      });

      test('comes back with the same stream, length and type', () async {
        final back = body.toTreble().toCadence();
        expect(back.stream, same(stream));
        expect((back.length, back.contentType), (2, 'application/cbor'));
        expect(await back.stream!.toList(), [
          [4, 5],
        ]);
      });

      test('with no length has no length in treble', () {
        expect(cadence.EncodedBody.stream(Stream.value([4])).toTreble().length, isNull);
      });
    });
  });
}
