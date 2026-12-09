import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/src/cddl.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

enum Colour { red, blue }

String cddl(SchemaDescription description) => CddlWriter().type(description);

/// The description of an object with one required text field [key].
Map<String, Object?> _bodyOf(String key) => {
  'type': 'object',
  'constraints': {
    'required': [key],
  },
  'children': {
    key: {'type': 'string'},
  },
};

void main() {
  group('a type', () {
    for (final (name, description, expected) in <(String, SchemaDescription, String)>[
      ('a text', const TextRule().describe(), 'tstr'),
      ('a text with limits', const TextRule(minLength: 1, maxLength: 8).describe(), 'tstr .size (1..8)'),
      (
        'a text with a minimum only has both ends of the range',
        const TextRule(minLength: 1).describe(),
        'tstr .size (1..18446744073709551615)',
      ),
      (
        'a range with a default is in parentheses',
        const SchemaDescription('integer', constraints: {'minimum': 1, 'maximum': 100, 'default': 20}),
        '(1..100) .default 20',
      ),
      (
        'a control operator with a default is in parentheses',
        const SchemaDescription('string', constraints: {'minLength': 1, 'maxLength': 9, 'default': 'x'}),
        '(tstr .size (1..9)) .default "x"',
      ),
      (
        'a pattern without its anchors',
        const TextRule(pattern: r'^[A-Z]{3}$', patternName: 'currency').describe(),
        'tstr .regexp "[A-Z]{3}"',
      ),
      ('a choice', const Choice(Colour.values).describe(), '("red" / "blue")'),
      ('a timestamp is tag 0', const Timestamp().describe(), 'tdate'),
      ('an integer in a range', const Integer(min: 1, max: 9).describe(), '1..9'),
      ('an integer with a minimum', const Integer(min: 1).describe(), 'int .ge 1'),
      ('a number', const Number(max: 1).describe(), 'float .le 1.0'),
      ('a decimal is tag 4', const DecimalRule().describe(), 'decfrac'),
      ('bytes', const Bytes(maxLength: 4).describe(), 'bstr .size (0..4)'),
      ('a flag', const Flag().describe(), 'bool'),
      ('a nullable text', const Nullable(TextRule()).describe(), 'tstr / null'),
      ('a list with limits', const Many(Integer(), minItems: 1, maxItems: 3).describe(), '[1*3 int]'),
      ('a list', const Many(Flag()).describe(), '[* bool]'),
      ('a map', const MapOf(Integer(), maxKeys: 5).describe(), '{ 0*5 tstr => int }'),
      ('a Lazy rule is the name of its rule', Lazy<Object?>(() => const Flag(), name: 'Tree').describe(), 'Tree'),
    ]) {
      test(name, () => expect(cddl(description), expected));
    }
  });

  test('a Lazy rule adds the rule of its shape one time', () {
    final writer = CddlWriter()..rule(const Many<Object?>(Lazy(_tree, name: 'Tree')).describe(), name: 'Forest');
    expect(writer.rules, {'Forest': '[* Tree]', 'Tree': '[* Tree]'});
  });

  test('an object marks the optional keys with ?, and a default of a value with .default', () {
    const description = SchemaDescription(
      'object',
      constraints: {
        'required': ['id'],
      },
      children: {
        'id': SchemaDescription('string'),
        'count': SchemaDescription('integer', constraints: {'default': 1}),
        'tags': SchemaDescription(
          'list',
          constraints: {'default': <Object?>[]},
          children: {'item': SchemaDescription('string')},
        ),
        'my key': SchemaDescription('boolean'),
      },
    );
    expect(cddl(description), '{ id: tstr, ? count: int .default 1, ? tags: [* tstr], ? "my key": bool }');
  });

  test('an object that is not strict accepts other keys', () {
    expect(cddl(const SchemaDescription('object', constraints: {'strict': false})), '{ * tstr => any }');
  });

  test('a union is a choice of maps, each with the discriminator as a value', () {
    const description = SchemaDescription(
      'union',
      constraints: {'discriminator': 'type'},
      children: {
        'full': SchemaDescription('object'),
        'amount': SchemaDescription(
          'object',
          constraints: {
            'required': ['value'],
          },
          children: {'value': SchemaDescription('integer')},
        ),
      },
    );
    expect(cddl(description), '{ type: "full" } / { type: "amount", value: int }');
  });

  test('a description with a name is a rule, and each use of it is the name of the rule', () {
    final writer = CddlWriter();
    const price = SchemaDescription('decimal', name: 'Price');
    final name = writer.rule(
      const SchemaDescription(
        'object',
        name: 'Item',
        constraints: {
          'required': ['price', 'prices'],
        },
        children: {
          'price': price,
          'prices': SchemaDescription('list', children: {'item': price}),
        },
      ),
    );
    expect(name, 'Item');
    expect(writer.text, 'Item = { price: Price, prices: [* Price] }\nPrice = decfrac\n');
  });

  test('two response bodies with no name get a rule each, with the status in the name', () {
    final text = cddlDocument({
      'Get': {
        'incoming': {'type': 'request'},
        'responses': {
          '200': {'body': _bodyOf('a')},
          '201': {'body': _bodyOf('b')},
        },
      },
      'One': {
        'incoming': {'type': 'request'},
        'responses': {
          '200': {'body': _bodyOf('c')},
        },
      },
    });
    expect(
      text,
      allOf(
        contains('GetResponse200 = { a: tstr }\n'),
        contains('GetResponse201 = { b: tstr }\n'),
        contains('OneResponse = { c: tstr }\n'),
      ),
    );
  });

  group('the CDDL of the example shop', () {
    final snapshot =
        jsonDecode(File('../../examples/shop/shop_service/test/contracts/v1.snapshot.json').readAsStringSync())
            as Map<String, Object?>;
    final text = cddlDocument(snapshot);

    test('has a rule for each body, and the rules Problem and Issue', () {
      final rules = text.split('\n').where((line) => line.contains(' = ')).map((line) => line.split(' = ').first);
      expect(rules, [
        'CreateProductBody',
        'OutgoingProduct',
        'CreateRefundBody',
        'OutgoingRefund',
        'OutgoingProductExport',
        'OutgoingProductPage',
        'PatchProductBody',
        'OutgoingProductList',
        'UpdateProductBody',
        'Problem',
        'Issue',
      ]);
    });

    test('has the types of the fields, the unions and no defaults', () {
      expect(text, allOf(contains('updatedAt: tdate'), contains('scope: { type: "full" } / { type: "lines", ')));
      expect(text, isNot(contains('.default "')));
    });
  });
}

/// A tree of lists: each item is a list of the same shape.
Schema<List<Object?>> _tree() => const Many<Object?>(Lazy(_tree, name: 'Tree'));
