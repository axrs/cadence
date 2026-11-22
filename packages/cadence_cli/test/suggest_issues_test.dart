import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/lints.dart';
import 'package:cadence_cli/src/suggest_issues.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

void main() {
  group('cadence check --suggest-issues', () {
    late Directory dir;
    late StringBuffer out;
    late List<List<String>> finds;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cadence_cli_');
      await File('${dir.path}/cadence.yaml').writeAsString(shop);
      out = StringBuffer();
      finds = [];
    });
    tearDown(() => dir.delete(recursive: true));

    Future<int> cli(List<String> arguments, Checked<List<FoundIssue>> found) => runCli(
      arguments,
      directory: dir,
      out: out,
      err: StringBuffer(),
      runner: FakeAppRunner(
        const Pass({
          'issues': <Object?>[],
          'snapshots': <Object?>[],
          'documented': {
            'CreateProduct': ['shop.sku_taken', 'cadence.forbidden'],
            'GetProduct': ['cadence.not_found'],
          },
        }),
      ),
      lints: (_) async => const Pass([]),
      finder: (folders) async {
        finds.add(folders);
        return found;
      },
    );

    FoundIssue issue(String endpoint, String kind, String code) =>
        FoundIssue(endpoint: endpoint, kind: kind, code: code, path: '${dir.absolute.path}/lib/a.dart', line: 7);

    test('writes each kind that the endpoint does not document, one time, and the exit code does not change', () async {
      final found = Pass([
        issue('CreateProduct', 'SkuTaken', 'shop.sku_taken'),
        issue('CreateProduct', 'SupplierInactive', 'shop.supplier_inactive'),
        issue('CreateProduct', 'SupplierInactive', 'shop.supplier_inactive'),
        issue('GetProduct', 'Gone', 'cadence.gone'),
        issue('Unknown', 'Gone', 'cadence.gone'),
      ]);
      expect(await cli(const ['check', '--suggest-issues'], found), exitOk);
      expect(finds.single.first, endsWith('lib'));
      final text = out.toString();
      expect(text, contains('--suggest-issues found 2 kind(s) that an endpoint does not document:\n'));
      expect(
        text,
        contains(
          '  - add SupplierInactive.info to CreateProduct.issues '
          '(shop.supplier_inactive, made at ${['lib', 'a.dart'].join(Platform.pathSeparator)}:7)\n',
        ),
      );
      expect(text, contains('  - add Gone.info to GetProduct.issues (cadence.gone, made at '));
      expect(text, isNot(contains('SkuTaken')));
      expect(text, endsWith('cadence check: no issues.\n'));
    });

    test('says so if each kind is documented', () async {
      expect(
        await cli(const ['check', '--suggest-issues'], Pass([issue('GetProduct', 'NotFound', 'cadence.not_found')])),
        exitOk,
      );
      expect(
        out.toString(),
        contains('--suggest-issues: each endpoint documents the kinds that its handler can give.'),
      );
    });

    test('says so if the analysis fails', () async {
      final failed = Fail<List<FoundIssue>>(Issues.single(Unexpected(StateError('no SDK'))));
      expect(await cli(const ['check', '--suggest-issues'], failed), exitOk);
      expect(out.toString(), contains('--suggest-issues could not run: cadence.unexpected.'));
    });

    test('without the option, does not run the analysis', () async {
      expect(await cli(const ['check'], const Pass([])), exitOk);
      expect(finds, isEmpty);
      expect(out.toString(), isNot(contains('--suggest-issues')));
    });
  });

  group('findIssues', () {
    test('gives no kind for a folder that does not exist', () async {
      expect((await findIssues(const ['no/such/folder'])).valueOrNull, isEmpty);
    });

    test(
      'follows the handlers of the example shop into their rules and stores',
      tags: 'e2e',
      () async {
        final found = (await findIssues(lintFolders(shopDirectory))).valueOrNull!;
        String where(FoundIssue issue) => '${issue.endpoint} ${issue.kind} ${issue.path.split(RegExp(r'[/\\]')).last}';
        final all = found.map(where).toSet();
        expect(
          all,
          containsAll([
            // The handler calls the rules of a draft.
            'CreateProduct UnknownSupplier product_draft_rules.dart',
            'GetProduct NotFound get_product_handler.dart',
            'CreateRefund RefundWindowExpired refund_rules.dart',
          ]),
        );
        // The handler calls the interface of the store. The analysis follows each implementation, and gives the
        // file of one of them for each endpoint and kind.
        const stores = {'product_store.dart', 'pg_product_store.dart', 'sqlite_product_store.dart'};
        for (final endpoint in ['CreateProduct', 'UpdateProduct']) {
          expect(
            all.where((line) => line.startsWith('$endpoint SkuTaken ')).map((line) => line.split(' ').lastOrNull),
            allOf(isNotEmpty, everyElement(isIn(stores))),
            reason: endpoint,
          );
        }
        expect(found.where((issue) => issue.kind == 'Unexpected'), isEmpty);
        expect(found.firstWhere((issue) => issue.kind == 'SkuTaken').code, 'shop.sku_taken');
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'cadence check --suggest-issues finds no kind that the example shop does not document',
      tags: 'e2e',
      () async {
        final out = StringBuffer();
        final err = StringBuffer();
        final code = await runCli(const ['check', '--suggest-issues'], directory: shopDirectory, out: out, err: err);
        expect(err.toString(), isEmpty);
        expect(code, exitOk);
        expect(
          out.toString(),
          contains('--suggest-issues: each endpoint documents the kinds that its handler can give.'),
        );
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });
}
