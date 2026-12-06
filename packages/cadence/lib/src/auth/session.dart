/// The sessions of browser callers, and the store that keeps them.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

/// The SHA-256 hash of the id of a session, in lower-case hexadecimal. A store keeps this hash, not the id.
///
/// The type is a view of the text, so each read of a `String` also works. A `SessionHash` and the id of the session
/// are different types, so a call cannot mix them. Make one with `Session.hashOf`.
extension type const SessionHash(String value) implements String {}

/// A session of a browser caller, as a store keeps it.
///
/// The store keeps only the [hash] of the id of the session. The browser keeps the id in a cookie. Thus a copy of
/// the store does not let an attacker use a session.
///
/// A session ends at the first of two times:
///
/// - [idleExpiresAt]: [idle] after the last use ([touchedAt]).
/// - [expiresAt]: the absolute end. A use does not move it.
final class Session {
  /// Makes the session of the [subject] with the id hash [hash].
  const Session({
    required this.hash,
    required this.subject,
    required this.createdAt,
    required this.touchedAt,
    required this.idle,
    required this.expiresAt,
    this.data = const {},
  });

  /// The SHA-256 hash of the id, in lower-case hexadecimal. See [hashOf].
  final SessionHash hash;

  /// The caller of the session, for example the id of a user.
  final String subject;

  /// The data of the session, for example the token of an upstream service. Each value is Data, so a store can
  /// write it as JSON.
  final Map<String, Object?> data;

  /// The time of the login.
  final DateTime createdAt;

  /// The time of the last use.
  final DateTime touchedAt;

  /// The time without a use after which the session ends.
  final Duration idle;

  /// The absolute end of the session.
  final DateTime expiresAt;

  /// The end of the session if the caller does not use it again: [idle] after [touchedAt], but not after [expiresAt].
  DateTime get idleExpiresAt {
    final idleEnd = touchedAt.add(idle);
    return idleEnd.isBefore(expiresAt) ? idleEnd : expiresAt;
  }

  /// Whether the session is live at [now]: [now] is before [idleExpiresAt].
  bool isLiveAt(DateTime now) => now.isBefore(idleExpiresAt);

  /// Returns a copy with the [hash], the [touchedAt] time and the [data] that you give.
  // A store changes only these fields. The subject and the times of the end stay the same for the life of the session.
  // ignore: avoid-incomplete-copy-with
  Session copyWith({SessionHash? hash, DateTime? touchedAt, Map<String, Object?>? data}) => .new(
    hash: hash ?? this.hash,
    subject: subject,
    createdAt: createdAt,
    touchedAt: touchedAt ?? this.touchedAt,
    idle: idle,
    expiresAt: expiresAt,
    data: data ?? this.data,
  );

  /// Makes a new id for a session: 32 random bytes in base64url with no padding, thus 43 characters.
  ///
  /// The [random] source must be cryptographically secure. The default is `Random.secure()`.
  static String newId({Random? random}) {
    final source = random ?? _secure;
    return base64Url.encode([for (var i = 0; i < 32; i++) source.nextInt(256)]).replaceAll('=', '');
  }

  /// Whether [id] has the shape of an id of [newId].
  static bool isId(String id) => _idShape.hasMatch(id);

  /// Gives the SHA-256 hash of the [id], in lower-case hexadecimal. A store keeps this hash, not the id.
  static SessionHash hashOf(String id) => SessionHash(sha256.convert(utf8.encode(id)).toString());

  static final _secure = Random.secure();
  static final _idShape = RegExp(r'^[A-Za-z0-9_-]{43}$');

  /// Shows the subject and the start of the hash. It does not show the data, because the data can be a secret.
  @override
  String toString() => 'Session($subject, ${hash.length < 8 ? hash : hash.substring(0, 8)})';
}

/// Keeps the sessions of browser callers.
///
/// Each key is the hash of the id of a session (`Session.hashOf`). The store never sees an id. Each method gives a
/// `Fail` for a failure of the store and does not throw. A session that is not live at the time `now` is the same
/// as a session that does not exist.
///
/// `runSessionStoreConformance` of `cadence_test` checks a store.
abstract interface class SessionStore {
  /// The kind of a session that exists: `Conflict` with the reason `session_exists`. [create] gives it.
  static const sessionExists = Conflict(reason: 'session_exists');

  /// Adds the [session]. If a session with the same hash exists, gives a `Fail` with [sessionExists].
  Future<Checked<void>> create(Session session);

  /// Gives the session with the [hash], or `Pass(null)` if there is no live session at [now].
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<Session?>> find(SessionHash hash, {required DateTime now});

  /// Sets the time of the last use of the session [hash] to [now]. The idle end moves, but the absolute end does
  /// not move.
  ///
  /// Gives `Pass(false)` if there is no live session at [now].
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<bool>> touch(SessionHash hash, {required DateTime now});

  /// Moves the live session [hash] to [newHash] as one atomic operation, and sets the time of the last use to [now].
  ///
  /// If you give [data], it replaces the data of the session. The subject, the login time and the absolute end do
  /// not change. After the call, [hash] finds no session. If two calls rotate the same session at the same time,
  /// only one gets the session. Gives `Pass(null)` if there is no live session at [now].
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<Session?>> rotate(
    SessionHash hash,
    SessionHash newHash, {
    required DateTime now,
    Map<String, Object?>? data,
  });

  /// Removes the session [hash]. If there is no such session, the result is also a `Pass`.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<void>> delete(SessionHash hash);

  /// Removes each session that is not live at [now], and gives the count of removed sessions.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<int>> purge({required DateTime now});
}
