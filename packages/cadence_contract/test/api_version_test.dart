import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

const v1 = ApiVersion.major(1);
const v2 = ApiVersion.major(2);
const december = ApiVersion.dated(Date(2026, 12, 1));

void main() {
  group('ApiVersion', () {
    test('parse reads a major version or a dated version with its scheme', () {
      expect(ApiVersion.parse(.major, '2').valueOrNull, v2);
      expect(ApiVersion.parse(.dated, '2026-12-01').valueOrNull, december);
    });

    for (final (raw, scheme) in [
      ('v2', VersionScheme.major),
      ('02', VersionScheme.major),
      ('0', VersionScheme.major),
      ('', VersionScheme.major),
      ('2', VersionScheme.dated),
      ('2026-02-30', VersionScheme.dated),
    ]) {
      test('parse gives InvalidFormat with the received text for "$raw", which is not a ${scheme.name} version', () {
        final issue = ApiVersion.parse(scheme, raw).issuesOrNull!.single;
        expect(issue.kind, const InvalidFormat(.apiVersion));
        expect(issue.received, isA<Recorded>().having((r) => r.value, 'value', raw));
      });
    }

    test('versions compare by number or by date, and a major version comes before a dated version', () {
      expect([v2, december, v1]..sort(), [v1, v2, december]);
      // The test compares a version with itself on purpose.
      // ignore: avoid-self-compare
      expect((v2 >= v1, v1 < v2, v1 >= v1), (true, true, true));
      expect(const ApiVersion.dated(Date(2027, 1, 1)).compareTo(december), 1);
    });

    test('equal versions are equal, and the text is the number or the date', () {
      expect(const ApiVersion.major(1), v1);
      expect(<ApiVersion>{v1, ApiVersion.parse(.major, '1').valueOrNull!}, hasLength(1));
      expect(('$v2', '$december'), ('2', '2026-12-01'));
      expect((v2.scheme, december.scheme), (VersionScheme.major, VersionScheme.dated));
    });
  });

  group('Versions', () {
    const v3 = ApiVersion.major(3);

    test('contains the versions of its range, and until is not in the range', () {
      expect([v1, v2, v3].where(Versions.all.contains), [v1, v2, v3]);
      expect([v1, v2, v3].where(const Versions.from(v2).contains), [v2, v3]);
      expect([v1, v2, v3].where(const Versions.range(from: v1, until: v3).contains), [v1, v2]);
    });

    test('overlaps a range that has a version in common', () {
      const early = Versions.range(from: v1, until: v2);
      expect(early.overlaps(const Versions.from(v2)), isFalse);
      expect(early.overlaps(const Versions.range(from: v1, until: v3)), isTrue);
      expect(const Versions.from(v2).overlaps(const Versions.from(v3)), isTrue);
      expect(Versions.all.overlaps(early), isTrue);
    });

    test('has a text and equality', () {
      expect(
        ['${Versions.all}', '${const Versions.from(v2)}', '${const Versions.range(from: v1, until: v2)}'],
        ['Versions.all', 'Versions.from(2)', 'Versions.range(from: 1, until: 2)'],
      );
      expect(const Versions.from(v2), Versions.from(ApiVersion.parse(.major, '2').valueOrNull!));
    });

    test('is Versions.all by default on an endpoint', () {
      const endpoint = Endpoint<String>.get(
        '/notes',
        name: 'GetNotes',
        incoming: RequestContract<String>(name: 'In', read: _readNothing),
        authentication: .none,
        responses: {},
      );
      expect(endpoint.versions, Versions.all);
    });
  });

  test('select calls the choice of the latest key on or before the version', () {
    final choices = {v2: () => 'two', v1: () => 'one'};
    expect(v1.select(choices), 'one');
    expect(v2.select(choices), 'two');
    expect(const ApiVersion.major(5).select(choices), 'two');
    expect(v1.select({v2: () => 'two'}), 'two');
  });

  group('ResponseSpec.byVersion', () {
    const first = Contract<String>(name: 'First', schema: TextRule(), toData: _same);
    const second = Contract<String>(name: 'Second', schema: TextRule(), toData: _same);
    const spec = ResponseSpec.byVersion([(v2, first), (ApiVersion.major(4), second)]);

    test('is by version, has no single contract, and is not a problem', () {
      expect((spec.isByVersion, spec.contract, spec.isProblem), (true, null, false));
    });

    for (final (major, name) in [(1, null), (2, 'First'), (3, 'First'), (4, 'Second'), (5, 'Second')]) {
      test('gives the contract ${name ?? 'null'} of the latest entry on or before the version $major', () {
        expect(spec.contractFor(ApiVersion.major(major))?.name, name);
      });
    }

    test('a response that is not by version gives its contract for each version', () {
      expect(const ResponseSpec.of(first).contractFor(v1)?.name, 'First');
      expect(const ResponseSpec.empty().contractFor(v1), isNull);
      expect(const ResponseSpec.of(first).isByVersion, isFalse);
    });

    test('has a text', () {
      expect('$spec', 'ResponseSpec.byVersion(2: First, 4: Second)');
    });
  });

  group('the version kinds', () {
    final retired = VersionRetired(v1, DateTime.utc(2027, 6, 30));

    for (final (kind, code, status, params) in <(IssueKind, String, int, Map<String, Object?>)>[
      (
        const VersionRequired(['path /v{version}', 'header api-version']),
        'cadence.version_required',
        400,
        {
          'sources': ['path /v{version}', 'header api-version'],
        },
      ),
      (
        const UnsupportedVersion(ApiVersion.major(9), [v1, v2]),
        'cadence.unsupported_version',
        400,
        {
          'requested': '9',
          'supported': ['1', '2'],
        },
      ),
      (
        const VersionConflict({'path': '2', 'header api-version': '1'}),
        'cadence.version_conflict',
        400,
        {
          'values': {'path': '2', 'header api-version': '1'},
        },
      ),
      (
        VersionRetired(v1, DateTime.utc(2027, 6, 30)),
        'cadence.version_retired',
        410,
        {'version': '1', 'sunset': '2027-06-30T00:00:00.000Z'},
      ),
    ]) {
      test('$code has the status $status, its params, and the source header', () {
        expect((kind.code, kind.status, kind.defaultSource), (code, status, IssueSource.header));
        expect(kind.params, params);
      });
    }

    test('have English messages', () {
      const english = EnglishIssueMessages();
      expect(english.message(Issue(const VersionRequired(['header api-version']))), contains('header api-version'));
      expect(
        english.message(Issue(const UnsupportedVersion(ApiVersion.major(9), [v1, v2]))),
        'The API version 9 is not supported. Use 1, 2',
      );
      expect(
        english.message(Issue(const VersionConflict({'path': '2', 'header api-version': '1'}))),
        'The API versions in path and header api-version do not agree',
      );
      expect(english.message(Issue(retired)), 'The API version 1 was retired on 2027-06-30');
      expect(english.message(Issue(const InvalidFormat(.apiVersion))), 'Must be an API version');
    });

    test('come after 405 and before 401 in the precedence', () {
      expect(Issues.of(Issue(const AuthenticationRequired()), rest: [Issue(retired)]).status, 410);
      expect(
        Issues.of(
          Issue(retired),
          rest: [
            Issue(const MethodNotAllowed('POST', ['GET'])),
          ],
        ).status,
        405,
      );
      expect(Issues.of(Issue(const Required()), rest: [Issue(const VersionConflict({}))]).status, 400);
    });
  });

  test('the hint AvailableIn gives the versions in the problem', () {
    final data = Problem.issueToData(Issue(const NotFound('product'), hint: const AvailableIn([v2])));
    expect(data['hint'], {
      'availableIn': ['2'],
    });
  });
}

Checked<String> _readNothing(RequestReader r) => r.build(() => '');

Object? _same(String value) => value;
