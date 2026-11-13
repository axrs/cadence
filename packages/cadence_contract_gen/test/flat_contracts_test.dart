import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_contract_gen/builder.dart';
import 'package:test/test.dart';

import 'fixtures/flat_contracts.dart';
import 'support/flat_twins.dart' as twin;
import 'support/resolve.dart';

Map<String, Object?> _snapshot(Contract<Object?> contract) => contract.describe().toData();

void main() {
  test('the part file is the same as the output of the generator', () async {
    final generated = generateContracts(
      await resolveLibrary('test/fixtures/flat_contracts.dart'),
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

  test('a request with no fields reads an empty request, and gives empty parts', () {
    expect(IncomingHealth.contract.parse(const RequestParts()).valueOrNull, isA<IncomingHealth>());
    final parts = IncomingHealth.contract.toRequest!(const IncomingHealth());
    expect([...parts.path.keys, ...parts.query.keys, ...parts.headers.keys], isEmpty);
    expect(parts.body, isNull);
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
      await resolveLibrary('test/invalid/invalid_contracts.dart'),
      partOf: 'invalid_contracts.dart',
    );
    expect(generated.source, isNull);
    expect(generated.errors, [
      'OutgoingBroken: the generator finds no rule for the type `Object` of `noRule`. Add a `@Rule`.',
      'OutgoingBroken: the `@Rule` of `wrongRule` gives `String`, but the field has the type `int`.',
      'OutgoingBroken: the field `when` has the type `Duration`. The generator cannot make its Data.',
      'OutgoingBroken: `@Present()` on `present` needs an incoming field of a nullable type.',
      'IncomingBroken: the field `noSource` needs one of `@Path`, `@Query`, `@Header`, `@CookieParam` or `@Body`.',
      'IncomingBroken: the field `page` of `@Query` has a type or a `@Default` that the request reader does not accept.',
      'IncomingBroken: a `@Body()` field needs `body: BodyRule.optional` or `BodyRule.required`.',
      for (final field in ['groups', 'byName', 'tags'])
        'IncomingNestedSets: the field `$field` has a `Set` inside another type. The generator makes only a field of '
            'the type `Set`.',
    ]);
  });

  group('the generated members', () {
    const price = OutgoingPrice(amount: '1.50', currency: 'NZD', note: 'a', count: 2);

    test('== and hashCode compare each field', () {
      expect(price, const OutgoingPrice(amount: '1.50', currency: 'NZD', note: 'a', count: 2));
      expect(price.hashCode, const OutgoingPrice(amount: '1.50', currency: 'NZD', note: 'a', count: 2).hashCode);
      expect(price, isNot(const OutgoingPrice(amount: '1.50', currency: 'NZD', note: 'a', count: 3)));
    });

    test('copyWith replaces the given fields, keeps the others, and can set a nullable field to null', () {
      expect(price.copyWith(count: 5), const OutgoingPrice(amount: '1.50', currency: 'NZD', note: 'a', count: 5));
      expect(price.copyWith(note: null).note, isNull);
      expect(price.copyWith().note, 'a');
    });

    test('toString shows each field, and redacts a sensitive field', () {
      expect(price.toString(), 'OutgoingPrice(amount: 1.50, currency: NZD, note: a, count: 2)');
      const note = IncomingNote('Lamp', quantity: 1, parent: null, comment: null, secret: 's3cret');
      expect(
        note.toString(),
        'IncomingNote(title: Lamp, quantity: 1, parent: null, comment: null, secret: <redacted>)',
      );
      expect(note.copyWith(title: 'Desk').title, 'Desk');
    });

    test('a map field compares its items', () {
      const request = IncomingUpdateNote(
        noteId: 'n',
        limit: 20,
        search: null,
        ifMatch: null,
        session: null,
        body: {'a': 'b'},
      );
      expect(request.copyWith(body: {'a': 'b'}), request);
      expect(request.copyWith(body: {'a': 'c'}), isNot(request));
    });
  });
}
