import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_contract_gen/builder.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'fixtures/flat_contracts.dart';
import 'support/flat_twins.dart' as twin;

final _collection = AnalysisContextCollection(includedPaths: [p.absolute('test')]);

Future<LibraryElement> _library(String path) async {
  final file = p.normalize(p.absolute(path));
  final result = await _collection.contextFor(file).currentSession.getResolvedLibrary(file);
  return (result as ResolvedLibraryResult).element;
}

Map<String, Object?> _snapshot(Contract<Object?> contract) => contract.describe().toData();

void main() {
  test('the part file is the same as the output of the generator', () async {
    final generated = generateContracts(
      await _library('test/fixtures/flat_contracts.dart'),
      partOf: 'flat_contracts.dart',
    );
    expect(generated.errors, isEmpty);
    expect(
      generated.source,
      File('test/fixtures/flat_contracts.g.dart').readAsStringSync().replaceAll('\r\n', '\n'),
      reason: 'Run `dart run build_runner build` in cadence_contract_gen.',
    );
  });

  test('each generated contract gives the same snapshot as its hand-written twin', () {
    expect(_snapshot(OutgoingPrice.contract), _snapshot(twin.outgoingPrice));
    expect(_snapshot(IncomingNote.contract), _snapshot(twin.incomingNote));
    expect(_snapshot(IncomingPing.contract), _snapshot(twin.incomingPing));
    expect(_snapshot(PriceRow.contract), _snapshot(twin.priceRow));
    expect(IncomingUpdateNote.contract.describe().toData(), twin.incomingUpdateNote.describe().toData());
    expect(IncomingUpdateNote.contract.body, BodyRule.required);
  });

  test('an outgoing contract has each key, with its wire key', () {
    const price = OutgoingPrice(amount: '1.50', currency: 'NZD', note: null, count: 2);
    final data = OutgoingPrice.contract.encode(price).valueOrNull;
    expect(data, {'amount': '1.50', 'currency_code': 'NZD', 'note': null, 'count': 2});
    expect(OutgoingPrice.contract.parse(data).valueOrNull?.currency, 'NZD');
  });

  test('an incoming body applies the defaults, the absent keys, the rule across fields and strict keys', () {
    final note = IncomingNote.contract.parse({'title': 'Lamp', 'parent': null}).valueOrNull!;
    expect((note.title, note.quantity, note.parent, note.comment, note.secret), ('Lamp', 1, null, null, null));

    final missing = IncomingNote.contract.parse({'title': 'Lamp', 'extra': 1}).issuesOrNull!;
    expect(missing.map((issue) => (issue.kind.code, issue.at.pointer)).toSet(), {
      ('cadence.required', '/parent'),
      ('cadence.unknown_field', '/extra'),
    });

    final tooMany = IncomingNote.contract.parse({'title': 'Lamp', 'parent': null, 'quantity': 9});
    expect(tooMany.issuesOrNull!.single.kind, isA<TooLarge>());
    expect(
      twin.incomingNote.parse({'title': 'Lamp', 'parent': null, 'quantity': 9}).issuesOrNull!.single.kind,
      isA<TooLarge>(),
    );

    expect(IncomingPing.contract.parse({'id': 'evt_1', 'live': true, 'other': 1}).valueOrNull?.live, isTrue);
    expect(PriceRow.contract.parse({'id': 'p', 'price_minor': 5, 'ratio': null, 'x': 1}).valueOrNull?.priceMinor, 5);
  });

  test('a request contract reads each part of the request', () {
    final request = IncomingUpdateNote.contract
        .parse(
          const RequestParts(
            path: {'noteId': 'n_1'},
            query: {
              'q': ['lamp'],
            },
            headers: {
              'if-match': ['"v1"'],
            },
            cookies: {'session': 's'},
            body: DecodedBody({'a': 'b'}),
          ),
        )
        .valueOrNull!;
    expect(
      (request.noteId, request.limit, request.search, request.ifMatch, request.session),
      ('n_1', 20, 'lamp', '"v1"', 's'),
    );
    expect(request.body, {'a': 'b'});
    expect(
      IncomingUpdateNote.contract.parse(const RequestParts(path: {'noteId': 'n_1'})).issuesOrNull!.single.kind.code,
      'cadence.required',
    );
  });

  test('the generator reports each problem of each class, and writes no source', () async {
    final generated = generateContracts(
      await _library('test/invalid/invalid_contracts.dart'),
      partOf: 'invalid_contracts.dart',
    );
    expect(generated.source, isNull);
    expect(generated.errors, [
      'OutgoingBroken: the field `noRule` has no `@Rule`. The generator does not find a rule from the Dart type yet.',
      'OutgoingBroken: the `@Rule` of `wrongRule` gives `String`, but the field has the type `int`.',
      'OutgoingBroken: the field `when` has the type `DateTime`. The generator does not make its Data yet.',
      'OutgoingBroken: `@Present()` on `present` needs an incoming field of a nullable type.',
      'IncomingBroken: the field `noSource` needs one of `@Path`, `@Query`, `@Header`, `@CookieParam` or `@Body`.',
      'IncomingBroken: the field `page` of `@Query` has a type or a `@Default` that the request reader does not accept.',
      'IncomingBroken: a `@Body()` field needs `body: BodyRule.optional` or `BodyRule.required`.',
    ]);
  });
}
