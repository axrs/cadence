/// Password hashes with Argon2id, in the PHC string format.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// The cost of one Argon2id hash. The fields are:
///
/// - `memory`: the memory in KiB.
/// - `passes`: the number of passes.
/// - `lanes`: the number of lanes.
/// - `length`: the length of the hash in bytes.
typedef _Argon2Cost = ({int memory, int passes, int lanes, int length});

/// Makes and verifies Argon2id password hashes (RFC 9106).
///
/// A hash is a PHC string, for example `$argon2id$v=19$m=19456,t=2,p=1$<salt>$<hash>`. The string contains the
/// parameters, thus you can change the parameters later, and the old hashes stay valid.
///
/// The default parameters are the minimum that OWASP recommends: 19 MiB of memory, 2 passes and 1 lane.
final class PasswordHasher {
  /// Makes the hasher with the memory in KiB, the passes and the lanes.
  const PasswordHasher({this.memoryKiB = 19456, this.iterations = 2, this.parallelism = 1});

  /// The memory of one hash, in KiB.
  final int memoryKiB;

  /// The number of passes over the memory.
  final int iterations;

  /// The number of lanes.
  final int parallelism;

  /// The largest memory that [verify] accepts in a stored hash, in KiB (1 GiB).
  static const maxMemoryKiB = 1 << 20;

  static final _phc = RegExp(
    r'^\$argon2id\$v=19\$m=(\d{1,7}),t=(\d{1,2}),p=(\d{1,2})\$([A-Za-z0-9+/]+)\$([A-Za-z0-9+/]+)$',
  );

  /// Makes the hash of [password] with a new random salt of 16 bytes.
  String hash(String password, {Random? random}) {
    final source = random ?? Random.secure();
    final salt = Uint8List.fromList(List.generate(16, (_) => source.nextInt(256)));
    final digest = _derive((memory: memoryKiB, passes: iterations, lanes: parallelism, length: 32), salt, password);
    return '\$argon2id\$v=19\$m=$memoryKiB,t=$iterations,p=$parallelism\$${_encode(salt)}\$${_encode(digest)}';
  }

  /// Whether [password] agrees with the [stored] hash. If [stored] is not a correct hash, gives `false`.
  ///
  /// This method compares the hashes in constant time. It does not throw.
  bool verify(String password, String stored) {
    final parsed = _parse(stored);
    if (parsed == null) return false;
    final (:cost, :salt, :expected) = parsed;
    try {
      return _sameBytes(_derive(cost, salt, password), expected);
    } on Object {
      // The library throws for parameters that it does not accept. Such a hash does not agree.
      return false;
    }
  }

  /// Gives the cost, the salt and the hash of the PHC text [stored], or `null` if the text is not a hash to verify.
  ///
  /// These values give `null`:
  ///
  /// - A cost that is too large or too small.
  /// - A salt of fewer than 8 bytes.
  /// - A hash of fewer than 16 bytes.
  ({_Argon2Cost cost, Uint8List salt, Uint8List expected})? _parse(String stored) {
    final match = _phc.firstMatch(stored);
    if (match == null) return null;
    final memory = int.parse(match.group(1)!);
    final passes = int.parse(match.group(2)!);
    final lanes = int.parse(match.group(3)!);
    final salt = _decode(match.group(4)!);
    final expected = _decode(match.group(5)!);
    if (memory > maxMemoryKiB || memory < 8 * lanes || passes < 1 || lanes < 1) return null;
    if (salt == null || expected == null || salt.length < 8 || expected.length < 16) return null;
    final cost = (memory: memory, passes: passes, lanes: lanes, length: expected.length);
    return (cost: cost, salt: salt, expected: expected);
  }

  /// `true` if [actual] and [expected] have the same bytes. The time does not depend on the first different byte.
  ///
  /// The two lists must have the same length.
  static bool _sameBytes(Uint8List actual, Uint8List expected) {
    var difference = 0;
    for (var i = 0; i < actual.length; i++) {
      // The lists have the same length, so the index is always in the range.
      // ignore: avoid-unsafe-collection-methods
      difference |= actual[i] ^ expected[i];
    }
    return difference == 0;
  }

  static Uint8List _derive(_Argon2Cost cost, Uint8List salt, String password) {
    final generator = Argon2BytesGenerator()
      ..init(
        Argon2Parameters(
          Argon2Parameters.ARGON2_id,
          salt,
          desiredKeyLength: cost.length,
          iterations: cost.passes,
          memory: cost.memory,
          lanes: cost.lanes,
        ),
      );
    return generator.process(Uint8List.fromList(utf8.encode(password)));
  }

  /// Encodes with the base64 alphabet of PHC strings, without padding.
  static String _encode(List<int> bytes) => base64.encode(bytes).replaceAll('=', '');

  /// Decodes the base64 text of a PHC string. Gives `null` if the text is not correct. This method does not throw.
  static Uint8List? _decode(String text) {
    if (text.length % 4 == 1) return null;
    try {
      return base64.decode(text.padRight((text.length + 3) ~/ 4 * 4, '='));
    } on FormatException {
      return null;
    }
  }

  @override
  String toString() => 'PasswordHasher(argon2id, m=$memoryKiB, t=$iterations, p=$parallelism)';
}
