import 'dart:typed_data';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/src/multipart_parts.dart';
import 'package:test/test.dart';
import 'package:treble/treble.dart' as treble;

/// Encodes the multipart body of [data], and decodes it with the `MultipartCodec` of cadence, as an app does.
Object? _roundTrip(Object? data) {
  final body = multipartOf(data).valueOrNull!.encode().valueOrNull!;
  final boundary = cadence.MediaType.tryParse(body.contentType!)!.parameters['boundary']!;
  return const cadence.MultipartCodec()
      .decode(Uint8List.fromList(body.bytes!), parameters: {'boundary': boundary})
      .valueOrNull;
}

void main() {
  test('an app decodes the same Data from the files and the fields', () {
    final image = DataFile.bytes([1, 2, 3], filename: 'lamp.png', declaredType: 'image/png');
    final decoded =
        _roundTrip({
              'image': image,
              'scans': [
                DataFile.bytes([4], filename: 'a.pdf', declaredType: 'application/pdf'),
                DataFile.bytes([5]),
              ],
              'alt': 'A lamp',
              'count': 3,
              'public': true,
              'takenAt': DataTimestamp(DateTime.utc(2026, 12, 16, 9, 30)),
              'price': DataDecimal(BigInt.from(1999), 2),
              'note': null,
              'tags': ['red', 'small'],
              'size': {'width': 10, 'height': 20},
            })!
            as Map<String, Object?>;

    final file = decoded['image']! as DataFile;
    expect(
      [file.filename, file.declaredType, file.bytes],
      [
        'lamp.png',
        'image/png',
        [1, 2, 3],
      ],
    );
    final scans = (decoded['scans']! as List).cast<DataFile>();
    expect(
      [
        for (final scan in scans) [scan.filename, scan.declaredType, scan.bytes],
      ],
      [
        [
          'a.pdf',
          'application/pdf',
          [4],
        ],
        [
          'scans',
          'application/octet-stream',
          [5],
        ],
      ],
    );
    expect({...decoded}..removeWhere((key, _) => key == 'image' || key == 'scans'), {
      'alt': 'A lamp',
      'count': '3',
      'public': 'true',
      'takenAt': '2026-12-16T09:30:00.000Z',
      'price': '19.99',
      'tags': ['red', 'small'],
      'size': {'width': 10, 'height': 20},
    });
  });

  test('a body with no field that needs JSON has no json part', () {
    final parts = multipartOf({'alt': 'x'}).valueOrNull!.parts;
    expect([for (final part in parts) (part.name, part is treble.FieldPart)], [('alt', true)]);
  });

  test('a body that is not a map, and a file with a stream, give InvalidRequestFailure', () {
    final stream = DataFile.stream(Stream.value([1]), filename: 'big.bin');
    for (final data in <Object?>[
      ['a'],
      {'file': stream},
      {
        'files': [stream],
      },
    ]) {
      expect((multipartOf(data) as treble.Err).failure, isA<treble.InvalidRequestFailure>());
    }
  });
}
