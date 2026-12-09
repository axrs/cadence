import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/routes_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';
import 'support/shop_snapshot.dart';

const _listing = {
  'routes': [
    {
      'method': 'GET',
      'path': '/products/{productId}',
      'endpoint': 'GetProduct',
      'authentication': 'none',
      'scopes': <String>[],
      'idempotency': 'none',
    },
  ],
  'warnings': <Object?>[],
};

/// A snapshot with an endpoint ListThings that sorts by `id` and `createdAt`, with the tie breaker `id`.
const _sortsOfThings = <String, Object?>{
  'ListThings': {
    'incoming': {
      'type': 'request',
      'children': {
        'query': {
          'type': 'object',
          'children': {
            'sort': {
              'type': 'string',
              'constraints': {
                'sorts': ['id', 'createdAt'],
                'tieBreaker': 'id',
              },
            },
          },
        },
      },
    },
  },
};

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> cli(List<String> arguments, FakeAppRunner runner) =>
      runCli(arguments, directory: dir, out: out, err: err, runner: runner);

  FakeAppRunner listing() =>
      FakeAppRunner(const Pass({'issues': [], 'listing': _listing, 'text': 'METHOD  PATH\nGET     /products'}));

  test('runs the routes runner of the configuration', () async {
    final runner = listing();
    await cli(const ['routes'], runner);
    final (name, source) = runner.runs.single;
    expect(name, 'routes');
    expect(source, contains("import 'package:shop_service/build_shop_app.dart' as app_library;"));
    expect(source, contains('final listing = all;'));
    expect(source, isNot(contains('cadence_test')));
  });

  test('with --anonymous, the runner lists only the anonymous routes', () async {
    final runner = listing();
    await cli(const ['routes', '--anonymous'], runner);
    expect(runner.runs.single.$2, contains('RouteListing(all.anonymous, warnings: all.warnings)'));
  });

  test('writes the listing as a table, and gives 0', () async {
    expect(await cli(const ['routes'], listing()), exitOk);
    expect(out.toString(), 'METHOD  PATH\nGET     /products\n');
  });

  test('with --json, writes the listing as JSON, and gives 0', () async {
    expect(await cli(const ['routes', '--json'], listing()), exitOk);
    expect(jsonDecode(out.toString()), _listing);
  });

  test('if the app does not build, lists every issue, and gives 1', () async {
    final runner = FakeAppRunner(
      const Pass({
        'issues': [
          {'code': 'cadence.required', 'pointer': '/routes/GetProduct', 'reason': 'GetProduct: a'},
          {'code': 'cadence.required', 'pointer': '/settings/work', 'reason': 'work: b'},
        ],
      }),
    );
    expect(await cli(const ['routes'], runner), exitProblem);
    expect(out.toString(), isEmpty);
    expect(err.toString().split('\n'), [
      'App.build found 2 issue(s), so there is no listing of the routes:',
      '  - cadence.required at /routes/GetProduct: GetProduct: a',
      '  - cadence.required at /settings/work: work: b',
      '',
    ]);
  });

  test('if a function of the configuration does not agree with its contract, gives 78', () async {
    expect(await cli(const ['routes'], FakeAppRunner(const Pass({'error': 'NoSuchMethodError'}))), exitConfig);
    expect(err.toString(), contains('cadence routes could not build the app with package:shop_service'));
  });

  FakeAppRunner export() => FakeAppRunner(
    Pass({
      'issues': const <Object?>[],
      'routes': const [
        {'method': 'GET', 'path': '/products/{productId}', 'endpoint': 'GetProduct'},
        {'method': 'POST', 'path': '/products', 'endpoint': 'CreateProduct'},
        {'method': 'GET', 'path': '/products', 'endpoint': 'ListProducts'},
      ],
      'versions': {'1': shopSnapshot(), '2': shopSnapshot()},
    }),
  );

  test('with --uses, the runner makes the snapshot of the contracts', () async {
    final runner = export();
    expect(await cli(const ['routes', '--uses', 'OutgoingProduct'], runner), exitOk);
    expect(runner.runs.single.$2, contains('contractSnapshot('));
  });

  test('with --uses, lists each endpoint that the contract gets to, with the versions and the parts', () async {
    await cli(const ['routes', '--uses', 'OutgoingProduct'], export());
    final lines = out.toString().trim().split('\n');
    expect(lines.first, startsWith('OutgoingProduct gets to '));
    expect(lines[1], matches(RegExp(r'^METHOD +PATH +ENDPOINT +USES$')));
    expect(
      lines,
      containsAll([
        matches(RegExp(r'^GET +/products/\{productId\} +GetProduct +v1 200, v2 200$')),
        matches(RegExp(r'^POST +/products +CreateProduct +v1 201, v2 201$')),
      ]),
    );
  });

  test('with --uses, lists an event that uses the contract', () async {
    expect(await cli(const ['routes', '--uses', 'ProductCreated'], export()), exitOk);
    expect(out.toString(), contains(RegExp(r'\nEVENT +v1, v2\n')));
  });

  test('with --uses and an unknown contract, gives 1', () async {
    expect(await cli(const ['routes', '--uses', 'Nothing'], export()), exitProblem);
    expect(err.toString(), 'There is no contract Nothing. Run cadence contracts to list the contracts.\n');
  });

  test('with --indexes, lists the index of each sort field and the tie breaker', () async {
    expect(await cli(const ['routes', '--indexes'], export()), exitOk);
    expect(out.toString().split('\n'), [
      'ENDPOINT      PATH       VERSIONS  INDEX',
      'ListProducts  /products  v1, v2    (name, id)',
      'ListProducts  /products  v1, v2    (updatedAt, id)',
      '',
      'The names are fields of the contracts. Use the column of each field in the index.',
      '',
    ]);
  });

  test('with --indexes --sql, writes a create index statement for each index of a known table', () async {
    await File('${dir.path}/cadence.yaml').writeAsString(
      '$shop\nindexes:\n  ListProducts: { table: shop.products, columns: { id: product_id } }\n',
    );
    final path = '${dir.path}/db/indexes.sql';
    expect(await cli(['routes', '--indexes', '--sql', path], export()), exitOk, reason: '$err');
    expect(out.toString(), 'cadence routes: 2 index statement(s) are in $path.\n');
    expect(File(path).readAsLinesSync(), [
      '-- The indexes of the sorts of the endpoints. cadence routes --indexes --sql wrote this file.',
      '-- Add the statements to a migration of the database. cadence does not connect to the database.',
      '',
      '-- ListProducts /products',
      'create index if not exists shop_products_name_product_id_idx on shop.products (name, product_id);',
      '',
      '-- ListProducts /products',
      'create index if not exists shop_products_updated_at_product_id_idx on shop.products (updated_at, product_id);',
    ]);
  });

  test('with --indexes --sql, two long index names with the same start stay different', () async {
    final table = 'shop.${'a' * 60}';
    await File('${dir.path}/cadence.yaml').writeAsString(
      '$shop\nindexes:\n  ListProducts: { table: $table, columns: { id: product_id } }\n',
    );
    final path = '${dir.path}/db/indexes.sql';
    expect(await cli(['routes', '--indexes', '--sql', path], export()), exitOk, reason: '$err');
    final names = File(
      path,
    ).readAsLinesSync().where((line) => line.startsWith('create index')).map((line) => line.split(' ')[5]).toList();
    expect(names, hasLength(2));
    expect(names.toSet(), hasLength(2));
    expect(names.map((name) => name.length), everyElement(63));
  });

  test('with --indexes --sql, an endpoint with no table gets a comment and the exit code 1', () async {
    final path = '${dir.path}/indexes.sql';
    expect(await cli(['routes', '--indexes', '--sql', path], export()), exitProblem);
    expect(File(path).readAsStringSync(), contains('-- ListProducts: no statement. Add indexes.ListProducts.table'));
    expect(err.toString(), contains('these endpoints have no table in indexes of cadence.yaml: ListProducts.'));
  });

  test('indexes in cadence.yaml needs a table, and SQL names', () {
    final parsed = parseCadenceConfig(
      '$shop\nindexes:\n  A: { columns: { id: x } }\n  B: { table: "bad name", other: 1 }\n  C: { table: t, columns: { id: "x y" } }\n',
    );
    expect(
      parsed.issuesOrNull!.map((issue) => '${issue.code} ${issue.at.pointer}'),
      unorderedEquals([
        'cadence.required /indexes/A/table',
        'cadence.unknown_field /indexes/B/other',
        'cadence.invalid_format /indexes/B/table',
        'cadence.invalid_format /indexes/C/columns/id',
      ]),
    );
  });

  test('the column of a field of an index is in snake case', () {
    expect(const IndexTable(table: 't').columnOf('updatedAt'), 'updated_at');
  });

  test('sortIndexes gives only the field if the field is the tie breaker', () {
    expect(
      sortIndexes({'1': _sortsOfThings}).map((index) => '${index.endpoint} ${index.columns} ${index.versions}'),
      ['ListThings [id] [1]', 'ListThings [createdAt, id] [1]'],
    );
  });

  test('with --indexes and no sort, says so', () async {
    final runner = FakeAppRunner(
      const Pass({
        'issues': <Object?>[],
        'routes': <Object?>[],
        'versions': {'1': <String, Object?>{}},
      }),
    );
    expect(await cli(const ['routes', '--indexes'], runner), exitOk);
    expect(out.toString(), 'No endpoint declares a sort, so the app needs no index for a sort.\n');
  });

  for (final arguments in const [
    ['routes', '--uses'],
    ['routes', '--uses', 'A', '--json'],
    ['routes', '--indexes', '--anonymous'],
    ['routes', '--uses', 'A', '--indexes'],
    ['routes', '--indexes', '--indexes'],
    ['routes', '--sql', 'a.sql'],
    ['routes', '--indexes', '--sql'],
  ]) {
    test('${arguments.join(' ')} gives 64', () async {
      expect(await cli(arguments, export()), exitUsage);
    });
  }

  test(
    'cadence routes --indexes lists the indexes of ListProducts of the example shop',
    tags: 'e2e',
    () async {
      final code = await runCli(const ['routes', '--indexes'], directory: shopDirectory, out: out, err: err);
      expect(err.toString(), isEmpty);
      expect(code, exitOk);
      expect(out.toString(), contains(RegExp(r'ListProducts +\S+ +v1 +\(updatedAt, id\)')));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'cadence routes --indexes --sql writes the indexes of the example shop on its products table',
    tags: 'e2e',
    () async {
      final path = '${dir.path}/indexes.sql';
      final code = await runCli(['routes', '--indexes', '--sql', path], directory: shopDirectory, out: out, err: err);
      expect(err.toString(), isEmpty);
      expect(code, exitOk);
      expect(
        File(path).readAsStringSync(),
        contains('create index if not exists products_updated_at_product_id_idx on products (updated_at, product_id);'),
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'cadence routes --anonymous --json lists the anonymous routes of the example shop',
    tags: 'e2e',
    () async {
      final code = await runCli(
        const ['routes', '--anonymous', '--json'],
        directory: shopDirectory,
        out: out,
        err: err,
      );
      expect(err.toString(), isEmpty);
      expect(code, exitOk);
      final routes = (jsonDecode(out.toString()) as Map<String, Object?>)['routes']! as List<Object?>;
      final endpoints = routes.cast<Map<String, Object?>>().map((route) => route['endpoint']);
      expect(endpoints, contains('GetProduct'));
      expect(endpoints, isNot(contains('CreateProduct')));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
