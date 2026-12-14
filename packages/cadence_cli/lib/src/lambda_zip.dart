/// The zip of a function of AWS Lambda with the custom runtime `provided.al2023`.
library;

import 'dart:convert';
import 'dart:typed_data';

/// The Unix mode of the file `bootstrap` in the zip: a regular file that each user can read and run (`0755`).
const bootstrapMode = 0x81ed;

/// Gives a zip with one file, `bootstrap`, with the [program] and the mode [bootstrapMode].
///
/// Lambda runs `bootstrap` with the mode in the zip. A zip that a tool of Windows makes has no Unix mode, so Lambda
/// cannot run the program. This zip has the same mode on each operating system. The file is stored, not
/// compressed, so the zip needs no library. The function does no I/O.
Uint8List lambdaZip(List<int> program) {
  final name = utf8.encode('bootstrap');
  final crc = _crc32(program);
  final local = _localHeader(name, crc, program.length);
  final central = _centralHeader(name, crc, program.length);
  final end = _endRecord(centralLength: central.length, centralOffset: local.length + program.length);
  return (BytesBuilder(copy: false)
        ..add(local)
        ..add(program)
        ..add(central)
        ..add(end))
      .takeBytes();
}

// The header before the data of the file. The version 2.0 and the method 0 (stored) need no library to read.
List<int> _localHeader(List<int> name, int crc, int size) => [
  ..._le32(0x04034b50),
  ..._le16(20),
  ..._le16(0),
  ..._le16(0),
  ..._dosTime,
  ..._le32(crc),
  ..._le32(size),
  ..._le32(size),
  ..._le16(name.length),
  ..._le16(0),
  ...name,
];

// The entry of the central directory. The high byte 3 of "made by" tells that the attributes are Unix attributes.
// The mode is in the high 16 bits of the external attributes.
List<int> _centralHeader(List<int> name, int crc, int size) => [
  ..._le32(0x02014b50),
  ..._le16(0x031e),
  ..._le16(20),
  ..._le16(0),
  ..._le16(0),
  ..._dosTime,
  ..._le32(crc),
  ..._le32(size),
  ..._le32(size),
  ..._le16(name.length),
  ..._le16(0),
  ..._le16(0),
  ..._le16(0),
  ..._le16(0),
  ..._le32(bootstrapMode << 16),
  ..._le32(0),
  ...name,
];

List<int> _endRecord({required int centralLength, required int centralOffset}) => [
  ..._le32(0x06054b50),
  ..._le16(0),
  ..._le16(0),
  ..._le16(1),
  ..._le16(1),
  ..._le32(centralLength),
  ..._le32(centralOffset),
  ..._le16(0),
];

/// The time and the date of the file: 00:00 on 1980-01-01, the first date of zip. The same program then gives the
/// same zip.
const _dosTime = [0, 0, 0x21, 0];

List<int> _le16(int value) => [value & 0xff, (value >> 8) & 0xff];

List<int> _le32(int value) => [value & 0xff, (value >> 8) & 0xff, (value >> 16) & 0xff, (value >> 24) & 0xff];

/// The table of the CRC-32 of each byte, with the polynomial of zip.
final List<int> _crcTable = List.generate(256, (index) {
  var crc = index;
  for (var bit = 0; bit < 8; bit++) {
    crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
  }
  return crc;
});

int _crc32(List<int> bytes) {
  var crc = 0xffffffff;
  for (final byte in bytes) {
    crc = _crcTable[(crc ^ byte) & 0xff] ^ (crc >> 8);
  }
  return crc ^ 0xffffffff;
}
