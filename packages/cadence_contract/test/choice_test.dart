import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

enum ProductInclude { images, availability }

enum Status { active, onHold }

String snake(Status status) => switch (status) {
  Status.active => 'active',
  Status.onHold => 'on_hold',
};

const include = Choice(ProductInclude.values);
const status = Choice(Status.values, wire: snake);

void main() {
  test('reads the name of each value', () {
    expect(include.parse('images').valueOrNull, ProductInclude.images);
    expect(include.parse('availability').valueOrNull, ProductInclude.availability);
  });

  test('reads the same text under each coercion', () {
    for (final coercion in Coercion.values) {
      expect(include.parse('images', context: ParseContext(coercion: coercion)).valueOrNull, ProductInclude.images);
    }
  });

  test('a text that is not a name is NotOneOf, with the allowed names and the received text', () {
    final issue = include.parse('bogus').issuesOrNull!.single;
    expect(issue.code, 'cadence.not_one_of');
    expect(issue.params, {
      'allowed': ['images', 'availability'],
    });
    expect((issue.received as Recorded).value, 'bogus');
  });

  test('the names are exact, so the case is important', () {
    expect(include.parse('Images').issuesOrNull!.single.code, 'cadence.not_one_of');
  });

  test('a value that is not a text is a TypeMismatch', () {
    expect(include.parse(1).issuesOrNull!.single.code, 'cadence.type_mismatch');
    expect(include.parse(null).issuesOrNull!.single.code, 'cadence.type_mismatch');
  });

  test('a value of the enum is accepted only from a store', () {
    expect(include.parse(ProductInclude.images).issuesOrNull!.single.code, 'cadence.type_mismatch');
    expect(
      include.parse(ProductInclude.images, context: const ParseContext.row('products')).valueOrNull,
      ProductInclude.images,
    );
  });

  test('wire gives other names, and the Dart names are not accepted', () {
    expect(status.parse('on_hold').valueOrNull, Status.onHold);
    expect(status.parse('onHold').issuesOrNull!.single.params, {
      'allowed': ['active', 'on_hold'],
    });
    expect(status.nameOf(Status.onHold), 'on_hold');
  });

  test('a subset of the values accepts only that subset', () {
    const onlyImages = Choice([ProductInclude.images]);
    expect(onlyImages.parse('availability').issuesOrNull!.single.params, {
      'allowed': ['images'],
    });
  });

  test('in a csv list from the query, each bad item has its own pointer', () {
    const list = Many(include, csv: true);
    final result = list.parse('images,bogus', context: ParseContext.forSource(IssueSource.query));
    final issue = result.issuesOrNull!.prefixed(const FieldKey('include')).under(IssueSource.query).single;
    expect((issue.pointer, issue.code), ('/query/include/1', 'cadence.not_one_of'));
  });

  test('describe gives a string with the wire names as enum', () {
    expect(status.describe().toData(), {
      'type': 'string',
      'constraints': {
        'enum': ['active', 'on_hold'],
      },
    });
  });
}
