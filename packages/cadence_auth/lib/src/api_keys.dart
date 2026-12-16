/// API keys: the format, the stored record, the issuer and the authenticator.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

import 'any_of.dart';

/// The parts of an API key: `sk_<environment>_<keyId>_<secret>`.
///
/// The prefix `sk_` helps secret scanners to find a key that leaked.
final class ApiKey {
  /// Makes the key from its parts.
  const ApiKey({required this.environment, required this.keyId, required this.secret});

  /// The prefix of each key.
  static const prefix = 'sk_';

  static final _format = RegExp(r'^sk_([a-z0-9]{1,16})_([0-9a-z]{8,64})_([0-9A-Za-z]{32,128})$');

  /// The environment, for example `live` or `test`.
  final String environment;

  /// The id of the key. It is not secret, and it can show in logs.
  final String keyId;

  /// The secret. Do not log it, and do not keep it.
  final String secret;

  /// Reads the parts of [text]. Gives `null` if [text] does not have the format of a key.
  static ApiKey? tryParse(String text) => switch (_format.firstMatch(text)) {
    final match? => .new(environment: match.group(1)!, keyId: match.group(2)!, secret: match.group(3)!),
    null => null,
  };

  /// Gives the SHA-256 hash of [secret]. The store keeps only this hash.
  static List<int> hashOf(String secret) => sha256.convert(utf8.encode(secret)).bytes;

  /// Gives the key as one text. Show it to the owner one time only.
  @override
  String toString() => '$prefix${environment}_${keyId}_$secret';
}

/// The record of an API key in a store. It does not contain the secret.
final class StoredApiKey {
  /// Makes the record.
  const StoredApiKey({
    required this.keyId,
    required this.environment,
    required this.owner,
    required this.secretHash,
    required this.createdAt,
    this.scopes = const {},
    this.expiresAt,
    this.lastUsedAt,
  });

  /// The id of the key.
  final String keyId;

  /// The environment of the key.
  final String environment;

  /// The owner of the key, for example the id of an account. An owner can have more than one key.
  final String owner;

  /// The SHA-256 hash of the secret.
  final List<int> secretHash;

  /// The scopes of the key.
  final Set<String> scopes;

  /// The time of the creation of the key.
  final DateTime createdAt;

  /// The time after which the key is not valid, or `null` if the key does not expire.
  final DateTime? expiresAt;

  /// The last time that a caller used the key, or `null`.
  final DateTime? lastUsedAt;

  /// Shows the id and the owner. It does not show the hash.
  @override
  String toString() => 'StoredApiKey($keyId, $owner)';
}

/// A new key: the text for the owner, and the record for the store.
typedef IssuedApiKey = ({ApiKey key, StoredApiKey stored});

/// Makes new API keys.
final class ApiKeyIssuer {
  /// Makes the issuer for the [environment]. The [random] source must be cryptographically secure.
  ApiKeyIssuer({this.environment = 'live', this.clock = const Clock.system(), Random? random})
    : _random = random ?? Random.secure();

  /// The environment of the keys.
  final String environment;

  /// The source of the current time.
  final Clock clock;

  final Random _random;

  static const _lower = '0123456789abcdefghijklmnopqrstuvwxyz';
  static const _mixed = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';

  /// Makes a key for the [owner].
  ///
  /// The id has 20 characters. The secret has 43 characters, which is more than 256 bits of randomness. Show the key
  /// to the owner one time, and keep only the record.
  IssuedApiKey issue({required String owner, Set<String> scopes = const {}, DateTime? expiresAt}) {
    final key = ApiKey(environment: environment, keyId: _text(_lower, 20), secret: _text(_mixed, 43));
    return (
      key: key,
      stored: StoredApiKey(
        keyId: key.keyId,
        environment: environment,
        owner: owner,
        secretHash: ApiKey.hashOf(key.secret),
        createdAt: clock.now(),
        scopes: scopes,
        expiresAt: expiresAt,
      ),
    );
  }

  String _text(String alphabet, int length) =>
      .fromCharCodes([for (var i = 0; i < length; i++) alphabet.codeUnitAt(_random.nextInt(alphabet.length))]);
}

/// Finds the stored key with the [keyId], or `Pass(null)` if there is no such key.
typedef ApiKeyLookup<D> = Future<Checked<StoredApiKey?>> Function(String keyId, D deps);

/// Writes the time of the last use of a key.
///
/// The authenticator calls it inside the work of the request, with the deps of the request. On a database with one
/// write connection, for example SQLite, write with the transaction of the deps. A write in a transaction of its own
/// waits for the write connection, which a request that writes holds.
///
/// Give a `Fail` if the write failed. The request continues, and the next request writes the time again. In a work
/// that only reads, give `Pass` and do not write, or write in a transaction of your own.
typedef ApiKeyTouch<D> = Future<Checked<void>> Function(String keyId, DateTime at, D deps);

/// Authenticates a caller with an API key.
///
/// The key is in the [header], or in `Authorization: Bearer sk_…`. The identity has:
///
/// - The subject `key:<keyId>`.
/// - The kind `CredentialKind.apiKey`.
/// - The scopes of the stored key.
/// - The claims `keyId` and `owner`.
///
/// An unknown key, a wrong secret, a key of another environment and an expired key give the same `401`. Only the
/// trace shows the reason.
final class ApiKeyAuthenticator<D> implements RecognisingAuthenticator<D> {
  /// Makes the authenticator.
  ///
  /// If you give an [environment], the authenticator refuses the keys of the other environments.
  ApiKeyAuthenticator({
    required this.lookup,
    this.header = 'x-api-key',
    this.environment,
    this.touch,
    this.issuer = 'api_key',
    this.touchInterval = const Duration(minutes: 1),
    this.clock = const Clock.system(),
  });

  /// Finds the stored key.
  final ApiKeyLookup<D> lookup;

  /// The name of the header with the key, in lower case.
  final String header;

  /// The environment of the keys that the authenticator accepts, or `null` for each environment.
  final String? environment;

  /// Writes the time of the last use, or `null`.
  final ApiKeyTouch<D>? touch;

  /// The value of `Identity.issuer`.
  final String issuer;

  /// The shortest time between two writes of the last use of one key.
  final Duration touchInterval;

  /// The source of the current time.
  final Clock clock;

  final _touched = <String, DateTime>{};

  /// A hash that the authenticator compares when the key is unknown. Thus an unknown key takes the same time.
  static final _absent = ApiKey.hashOf('absent');

  @override
  List<String> get challenges => ['ApiKey header="$header"'];

  /// Whether the request has the [header], or a bearer token with the prefix `sk_`.
  @override
  bool recognises(RawRequest request) => _credential(request) != null;

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D deps) async {
    final text = _credential(request);
    if (text == null) return Anonymous(challenges: challenges);
    final key = ApiKey.tryParse(text);
    if (key == null) return _refuse('malformed');
    final found = await lookup(key.keyId, deps);
    if (found case Fail(:final issues)) return Refused(issues);
    final stored = found.valueOrNull;
    final matches = constantTimeEquals(ApiKey.hashOf(key.secret), stored?.secretHash ?? _absent);
    if (stored == null) return _refuse('unknown_key');
    final now = clock.now();
    if (_refusal(stored, key, matches: matches, now: now) case final reason?) return _refuse(reason);
    return Authenticated(_identityOf(stored), warnings: await _recordUse(deps, stored, now));
  }

  /// Gives the identity of the [stored] key.
  Identity _identityOf(StoredApiKey stored) => Identity(
    subject: 'key:${stored.keyId}',
    issuer: issuer,
    kind: .apiKey,
    scopes: stored.scopes,
    claims: {'keyId': stored.keyId, 'owner': stored.owner},
  );

  /// Gives the reason to refuse the [key] with the [stored] key at [now], or `null` if the key is good.
  ///
  /// The [matches] value tells if the secret agrees. The environments must agree, and the key must not be expired.
  String? _refusal(StoredApiKey stored, ApiKey key, {required bool matches, required DateTime now}) {
    if (!matches) return 'secret';
    if (stored.environment != key.environment || (environment != null && key.environment != environment)) {
      return 'environment';
    }
    if (stored.expiresAt case final expiresAt? when !now.isBefore(expiresAt)) return 'expired';
    return null;
  }

  /// Gives the key of the request, or `null` if the request has no key.
  ///
  /// If the request has two keys, the result is an empty text, and thus the key is malformed.
  String? _credential(RawRequest request) {
    final values = request.headers.values(header);
    if (values.isNotEmpty) return values.length == 1 ? values.single.trim() : '';
    final bearer = [
      for (final value in request.headers.values('authorization'))
        if (_bearerKey.firstMatch(value) case final match?) match.group(1)!,
    ];
    return bearer.isEmpty ? null : (bearer.length == 1 ? bearer.single : '');
  }

  /// Records the last use of the [stored] key at [now] with `touch`. Gives the issues of a failed write, or `null`.
  ///
  /// The design keeps the last use of a key. A key gets a maximum of one write for each `touchInterval`. The time
  /// is kept only after the write passed, so the next request writes it again after a failure.
  Future<Issues?> _recordUse(D deps, StoredApiKey stored, DateTime now) async {
    final write = touch;
    if (write == null) return null;
    final last = _touched[stored.keyId] ?? stored.lastUsedAt;
    if (last != null && now.difference(last) < touchInterval) return null;
    final written = await write(stored.keyId, now, deps);
    if (written is Pass) _touched[stored.keyId] = now;
    return written.issuesOrNull;
  }

  Refused _refuse(String reason) => .new(Issues.single(AuthenticationInvalid(reason)), challenges: challenges);

  @override
  String toString() => 'ApiKeyAuthenticator($header)';
}

/// A key in `Authorization: Bearer sk_…`. A bearer token without the prefix is not an API key.
final _bearerKey = RegExp(r'^\s*bearer\s+(sk_\S*)\s*$', caseSensitive: false);
