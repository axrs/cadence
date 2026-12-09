import 'dart:convert';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// A fast hasher for tests. Do not use these parameters in production.
const fast = PasswordHasher(memoryKiB: 64, iterations: 1);

RawRequest request(List<String> authorization) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse('/admin'),
  headers: Headers.of({'authorization': authorization}),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

String basic(String text) => 'Basic ${base64.encode(utf8.encode(text))}';

String? reasonOf(AuthOutcome outcome) => switch (outcome) {
  Refused(:final issues) => (issues.single.kind as AuthenticationInvalid).reason,
  Anonymous() || Authenticated() => null,
};

void main() {
  group('PasswordHasher', () {
    test('the default hash is a PHC string, and it verifies only the same password', () {
      const hasher = PasswordHasher();
      final hash = hasher.hash('correct horse', random: Random(1));
      expect(hash, matches(RegExp(r'^\$argon2id\$v=19\$m=19456,t=2,p=1\$[A-Za-z0-9+/]{22}\$[A-Za-z0-9+/]{43}$')));
      expect((hasher.verify('correct horse', hash), hasher.verify('correct horse!', hash)), (true, false));
    });

    test('a hash keeps its parameters, so a hasher with other parameters verifies it', () {
      final hash = fast.hash('pw');
      expect(const PasswordHasher().verify('pw', hash), isTrue);
    });

    test('a stored salt or hash with bits after the end of the base64 does not verify, and does not throw', () {
      final hash = fast.hash('pw');
      final parts = hash.split(r'$');
      final badSalt = [...parts.take(4), 'AB', parts.last].join(r'$');
      expect(fast.verify('pw', badSalt), isFalse);
      final badHash = [...parts.take(5), '${parts.last.substring(0, parts.last.length - 2)}AB'].join(r'$');
      expect(fast.verify('pw', badHash), isFalse);
    });

    test('two hashes of one password have different salts', () {
      expect(fast.hash('pw'), isNot(fast.hash('pw')));
    });

    for (final (name, storedOf) in <(String, String Function(String hash))>[
      ('an empty text', (_) => ''),
      ('the password', (_) => 'pw'),
      ('a hash of argon2i', (hash) => hash.replaceFirst('argon2id', 'argon2i')),
      ('a hash of version 16', (hash) => hash.replaceFirst('v=19', 'v=16')),
      ('a hash with too much memory', (hash) => hash.replaceFirst('m=64', 'm=9999999')),
      ('a hash with no iterations', (hash) => hash.replaceFirst('t=1', 't=0')),
      ('a hash that is cut', (hash) => hash.substring(0, hash.length - 10)),
    ]) {
      test('a stored hash that is $name does not verify', () {
        expect(fast.verify('pw', storedOf(fast.hash('pw'))), isFalse);
      });
    }
  });

  group('BasicAuthenticator', () {
    late BasicAuthenticator<String> authenticator;
    late List<String> lookups;

    setUp(() {
      lookups = [];
      final users = {
        'ada': StoredPassword(username: 'ada', passwordHash: fast.hash('p:ss wörd'), scopes: const {'admin'}),
      };
      authenticator = BasicAuthenticator<String>(
        realm: 'shop',
        hasher: fast,
        lookup: (username, deps) async {
          lookups.add(username);
          return Pass(users[username]);
        },
      );
    });

    test('a correct user and password give the identity, and the password can contain a colon', () async {
      final outcome = await authenticator.authenticate(request([basic('ada:p:ss wörd')]), 'd');
      final identity = (outcome as Authenticated).identity;
      expect((identity.subject, identity.kind, identity.issuer), ('basic:ada', CredentialKind.user, 'basic'));
      expect(identity.scopes, {'admin'});
    });

    for (final (name, headers) in [
      ('no credentials', <String>[]),
      ('a Bearer credential', ['Bearer a.b.c']),
    ]) {
      test('a request with $name is anonymous, with the challenge', () async {
        final outcome = await authenticator.authenticate(request(headers), 'd');
        expect((outcome as Anonymous).challenges, ['Basic realm="shop", charset="UTF-8"']);
      });
    }

    test('the scheme basic is recognised in lower case', () {
      expect(authenticator.recognises(request(['basic abc'])), isTrue);
    });

    test('an unknown user and a wrong password give the same 401, and only the reason differs', () async {
      final unknown = await authenticator.authenticate(request([basic('bob:p:ss wörd')]), 'd');
      final wrong = await authenticator.authenticate(request([basic('ada:wrong')]), 'd');
      expect((reasonOf(unknown), reasonOf(wrong)), ('unknown_user', 'password'));
      expect((unknown as Refused).challenges, (wrong as Refused).challenges);
      expect(unknown.issues.single.code, wrong.issues.single.code);
    });

    for (final (name, headers) in [
      ('no credential', ['Basic']),
      ('a credential that is not base64', ['Basic ***']),
      ('no colon', [basic('no-colon')]),
      ('no user', [basic(':password')]),
      (
        'bytes that are not UTF-8',
        [
          'Basic ${base64.encode([0xff, 0x3a, 0x61])}',
        ],
      ),
      ('a credential that is too long', ['Basic ${'a' * 1028}']),
      ('two headers', [basic('ada:p:ss wörd'), basic('ada:p:ss wörd')]),
    ]) {
      test('a credential with $name is malformed, and the store does not get it', () async {
        expect(reasonOf(await authenticator.authenticate(request(headers), 'd')), 'malformed');
        expect(lookups, isEmpty);
      });
    }

    test('a failed lookup gives its issues', () async {
      final failing = BasicAuthenticator<String>(
        hasher: fast,
        lookup: (_, _) async => Fail(Issues.single(const Unavailable())),
      );
      final outcome = await failing.authenticate(request([basic('ada:x')]), 'd');
      expect((outcome as Refused).issues.single.code, 'cadence.unavailable');
    });

    test('in AnyOf, a Basic credential goes to the Basic authenticator', () async {
      final anyOf = AnyOf<String>([authenticator]);
      expect(await anyOf.authenticate(request([basic('ada:p:ss wörd')]), 'd'), isA<Authenticated>());
    });
  });
}
