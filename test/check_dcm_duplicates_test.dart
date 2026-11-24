import 'package:test/test.dart';

import '../tool/src/dcm_duplicates.dart';

const kScope = 'packages/*/lib';

const kOutput =
    '\x1B[2K\r⠙ Analyzing code duplications...\x1B[2K\r\x1B[2K\r⠹ Analyzing code duplications in 132 files '
    '(1/24 contexts)... 0.2s\x1B[2K\r✔ Analysis is completed. Preparing the results: 6.8s\n'
    '\n'
    r'• packages\cadence\lib\src\http\raw_request.dart:52:3 has a duplicate method withTraceId at '
    r'packages\cadence\lib\src\http\raw_request.dart:63:3'
    '\r\n'
    '\x1B[33m•\x1B[0m packages/cadence_cli/lib/src/local_issuer_seed.dart:90:1 has a duplicate function _windowsUser '
    'at packages/cadence_uploads/lib/src/owner_only.dart:26:1\n'
    'â€¢ packages/a.dart:4:1 has a duplicate constructor ShopDeps.bound at packages/b.dart:9:1\n'
    '\n'
    '✖ total code duplications - 3\n'
    'Update available! 1.39.1 -> 1.40.4\n';

DcmDuplicate copy(String first, String second, String name) =>
    DcmDuplicate(scope: kScope, first: first, second: second, kind: 'method', name: name);

void main() {
  group('parseDcmDuplicates', () {
    test('reads each copy, with no colors, no progress and / in the paths', () {
      final (:found, :problem) = parseDcmDuplicates(kScope, kOutput);
      expect(problem, isNull);
      expect(found.map((each) => '$each'), [
        'packages/*/lib: packages/cadence/lib/src/http/raw_request.dart | '
            'packages/cadence/lib/src/http/raw_request.dart | method withTraceId',
        'packages/*/lib: packages/cadence_cli/lib/src/local_issuer_seed.dart | '
            'packages/cadence_uploads/lib/src/owner_only.dart | function _windowsUser',
        'packages/*/lib: packages/a.dart | packages/b.dart | constructor ShopDeps.bound',
      ]);
    });

    test('the output with no copies gives no copies and no problem', () {
      final (:found, :problem) = parseDcmDuplicates(kScope, '✔ no code duplications found!\n');
      expect(found, isEmpty);
      expect(problem, isNull);
    });

    test('the limit of the license is a problem, not zero copies', () {
      const output =
          'Unable to show 162 found issues as the analyzed lines of code exceed your plan limit.\n'
          'Consider upgrading to DCM Teams to have unlimited lines of analyzed code.\n';
      final (:found, :problem) = parseDcmDuplicates(kScope, output);
      expect(found, isEmpty);
      expect(problem, contains('DCM did not show 162 copies'));
    });

    test('an output with no total is a problem', () {
      expect(parseDcmDuplicates(kScope, 'Oops, something went wrong.\n').problem, contains('has no total'));
    });

    test('a total that is not the number of copies read is a problem', () {
      final output = kOutput.replaceFirst('duplications - 3', 'duplications - 4');
      expect(parseDcmDuplicates(kScope, output).problem, contains('DCM found 4 copies, but the script read 3'));
    });
  });

  group('the baseline', () {
    final found = [
      copy('packages/b.dart', 'packages/c.dart', 'run'),
      copy('packages/a.dart', 'packages/b.dart', 'find'),
      const DcmDuplicate(scope: 'packages/x/test', first: 't/a.dart', second: 't/b.dart', kind: 'function', name: 'f'),
    ];

    test('dcmDuplicateBaseline puts the scopes and the entries in order, with no line numbers', () {
      expect(dcmDuplicateBaseline(found), {
        'packages/*/lib': [
          'packages/a.dart | packages/b.dart | method find',
          'packages/b.dart | packages/c.dart | method run',
        ],
        'packages/x/test': ['t/a.dart | t/b.dart | function f'],
      });
    });

    test('readDcmDuplicateBaseline reads the JSON that dcmDuplicateBaseline gives', () {
      final baseline = dcmDuplicateBaseline(found);
      expect(readDcmDuplicateBaseline(baseline), baseline);
    });

    test('compareDcmDuplicates gives the new copies and the stale entries', () {
      final (:added, :stale) = compareDcmDuplicates({
        'packages/*/lib': [
          'packages/a.dart | packages/b.dart | method find',
          'packages/a.dart | packages/d.dart | method gone',
        ],
      }, found);
      expect(added, [
        'packages/*/lib: packages/b.dart | packages/c.dart | method run',
        'packages/x/test: t/a.dart | t/b.dart | function f',
      ]);
      expect(stale, ['packages/*/lib: packages/a.dart | packages/d.dart | method gone']);
    });

    test('compareDcmDuplicates counts an entry that is two times in the baseline', () {
      final twice = [copy('a.dart', 'b.dart', 'handle'), copy('a.dart', 'b.dart', 'handle')];
      final once = {
        kScope: ['a.dart | b.dart | method handle'],
      };
      expect(compareDcmDuplicates(once, twice).added, ['packages/*/lib: a.dart | b.dart | method handle']);
      final (:added, :stale) = compareDcmDuplicates(dcmDuplicateBaseline(twice), twice);
      expect([...added, ...stale], isEmpty);
    });
  });
}
