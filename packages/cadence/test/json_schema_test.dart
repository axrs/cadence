import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

enum Colour { red, blue }

final class Price {
  const Price(this.amount, this.currency);
  final DataDecimal amount;
  final String currency;

  static const contract = Contract<Price>(name: 'Price', schema: ObjectRule(_read), toData: _toData);

  static Checked<Price> _read(ObjectReader f) {
    final amount = f.required('amount', const DecimalRule(maxScale: 2));
    final currency = f.required('currency', const TextRule(pattern: r'^[A-Z]{3}$', patternName: 'currency'));
    return f.build(() => Price(amount.value, currency.value));
  }

  static Object? _toData(Price p) => {'amount': p.amount, 'currency': p.currency};
}

final class Item {
  const Item(this.name, this.price, this.colour, this.parts, this.note, this.discount);
  final String name;
  final Price price;
  final Colour colour;
  final List<Item> parts;
  final String? note;
  final Price? discount;

  static const contract = Contract<Item>(name: 'Item', schema: ObjectRule(_read), toData: _toData);

  static Checked<Item> _read(ObjectReader f) {
    final name = f.required('name', const TextRule(trim: true, minLength: 1, maxLength: 80));
    final price = f.required('price', Price.contract.schema);
    final colour = f.required('colour', const Choice(Colour.values));
    final parts = f.withDefault<List<Item>>(
      'parts',
      Many(Lazy<Item>(() => Item.contract.schema, name: 'Item'), maxItems: 5),
      const [],
    );
    final note = f.nullable('note', const TextRule());
    final discount = f.optional('discount', Price.contract.schema);
    return f.build(() => Item(name.value, price.value, colour.value, parts.value, note.value, discount.value));
  }

  static Object? _toData(Item i) => {'name': i.name};
}

Map<String, Object?> jsonSchema(SchemaDescription description) => JsonSchemaWriter().schema(description);

/// The schema of the price of an item.
const priceSchema = {
  'type': 'object',
  'properties': {
    'amount': {
      'type': 'string',
      'format': 'decimal',
      'x-cadence': {'maxScale': 2},
    },
    'currency': {
      'type': 'string',
      'pattern': r'^[A-Z]{3}$',
      'x-cadence': {'patternName': 'currency'},
    },
  },
  'required': ['amount', 'currency'],
  'additionalProperties': false,
};

/// The schema of each field of an item. An optional field also accepts null, and `parts` refers to the root.
final itemProperties = <(String, Map<String, Object?>)>[
  ('price', priceSchema),
  (
    'discount',
    {
      ...priceSchema,
      'type': ['object', 'null'],
    },
  ),
  (
    'note',
    {
      'type': ['string', 'null'],
    },
  ),
  (
    'name',
    {
      'type': 'string',
      'minLength': 1,
      'maxLength': 80,
      'x-cadence': {'trim': true},
    },
  ),
  (
    'parts',
    {
      'type': 'array',
      'items': {
        r'$ref': '#',
        'x-cadence': {'maxDepth': 32},
      },
      'maxItems': 5,
      'default': <Object?>[],
    },
  ),
];

/// The schema of the union of `full` and `amount`.
const unionSchema = {
  'oneOf': [
    {
      'type': 'object',
      'additionalProperties': false,
      'title': 'full',
      'properties': {
        'type': {'const': 'full'},
      },
      'required': ['type'],
    },
    {
      'type': 'object',
      'properties': {
        'type': {'const': 'amount'},
        'value': {'type': 'integer'},
      },
      'required': ['type', 'value'],
      'additionalProperties': false,
      'title': 'amount',
    },
  ],
  'x-cadence': {'discriminator': 'type'},
};

/// The schema of a tree: a list of trees, to a depth of 4.
const treeSchema = {
  'type': 'array',
  'items': {
    r'$ref': '#/components/schemas/Tree',
    'x-cadence': {'maxDepth': 4},
  },
};

void main() {
  group('a scalar', () {
    for (final (name, description, expected) in <(String, SchemaDescription, Map<String, Object?>)>[
      (
        'a text with its limits, and its pattern name in x-cadence',
        const TextRule(minLength: 1, maxLength: 8, pattern: '^a', patternName: 'a_word').describe(),
        {
          'type': 'string',
          'minLength': 1,
          'maxLength': 8,
          'pattern': '^a',
          'x-cadence': {'patternName': 'a_word'},
        },
      ),
      ('a timestamp', const Timestamp().describe(), {'type': 'string', 'format': 'date-time'}),
      ('a uuid', const Uuid().describe(), {'type': 'string', 'format': 'uuid'}),
      (
        'an integer',
        const Integer(min: 1, max: 9, multipleOf: 2).describe(),
        {'type': 'integer', 'minimum': 1, 'maximum': 9, 'multipleOf': 2},
      ),
      ('a number', const Number(min: 0).describe(), {'type': 'number', 'minimum': 0}),
      (
        'a decimal is a text, with its scale in x-cadence',
        const DecimalRule(maxScale: 2).describe(),
        {
          'type': 'string',
          'format': 'decimal',
          'x-cadence': {'maxScale': 2},
        },
      ),
      ('a flag', const Flag().describe(), {'type': 'boolean'}),
      (
        'bytes are base64url',
        const Bytes(maxLength: 16).describe(),
        {
          'type': 'string',
          'contentEncoding': 'base64url',
          'x-cadence': {'maxLength': 16},
        },
      ),
      (
        'a choice is an enum',
        const Choice(Colour.values).describe(),
        {
          'type': 'string',
          'enum': ['red', 'blue'],
        },
      ),
      (
        'a nullable text also accepts null',
        const Nullable(TextRule()).describe(),
        {
          'type': ['string', 'null'],
        },
      ),
      (
        'a deprecated field',
        const DeprecatedField(Integer(), since: '2026-01-01').describe(),
        {
          'type': 'integer',
          'deprecated': true,
          'x-cadence': {'deprecatedSince': '2026-01-01'},
        },
      ),
      (
        'an unknown type keeps its type in x-cadence',
        const SchemaDescription('filters'),
        {
          'x-cadence': {'type': 'filters'},
        },
      ),
    ]) {
      test(name, () => expect(jsonSchema(description), expected));
    }
  });

  test('a group of together is dependentRequired, and stays in the extension for the rule of null', () {
    final schema = jsonSchema(const ObjectRule(_readGroups).describe());
    expect(schema['dependentRequired'], {
      'amount': ['currency'],
      'currency': ['amount', 'rate'],
      'rate': ['currency'],
    });
    expect(schema['x-cadence'], {
      'together': [
        ['amount', 'currency'],
        ['currency', 'rate'],
      ],
    });
  });

  test('an object with no group has no dependentRequired', () {
    expect(jsonSchema(Price.contract.schema.describe()), isNot(contains('dependentRequired')));
  });

  test('a list and a map', () {
    expect(jsonSchema(const Many(Integer(), minItems: 1, unique: true).describe()), {
      'type': 'array',
      'items': {'type': 'integer'},
      'minItems': 1,
      'uniqueItems': true,
    });
    expect(jsonSchema(const MapOf(Flag(), maxKeys: 3).describe()), {
      'type': 'object',
      'additionalProperties': {'type': 'boolean'},
      'maxProperties': 3,
    });
  });

  group('the document of a contract', () {
    final document = JsonSchemaWriter().document(Item.contract.describe());
    final properties = document['properties']! as Map<String, Object?>;

    test('has the contract as its root, with no definitions', () {
      expect((document[r'$schema'], document['title'], document['type']), (jsonSchemaDialect, 'Item', 'object'));
      expect(document['required'], ['name', 'price', 'colour', 'note']);
      expect(document['additionalProperties'], false);
      expect(document.containsKey(r'$defs'), isFalse);
    });

    for (final (name, schema) in itemProperties) {
      test('gives the field $name its schema', () {
        expect(properties[name], schema);
      });
    }
  });

  test('a description with a name in another document is a definition, and each use is a \$ref', () {
    final writer = JsonSchemaWriter();
    final list = SchemaDescription('list', children: {'item': Price.contract.describe()});
    final document = writer.document(
      SchemaDescription('object', children: {'a': Price.contract.describe(), 'b': list}),
    );
    final properties = document['properties']! as Map<String, Object?>;
    expect(properties['a'], {r'$ref': r'#/$defs/Price'});
    expect((properties['b']! as Map)['items'], {r'$ref': r'#/$defs/Price'});
    expect((document[r'$defs']! as Map).keys, ['Price']);
  });

  test('a union is a oneOf, and each variant has the discriminator as a const', () {
    const union = Union<Object>('type', {'full': ObjectRule(_empty), 'amount': ObjectRule(_amount)});
    expect(jsonSchema(union.describe()), unionSchema);
  });

  test('a Lazy rule with no contract of its name gives a definition of its shape, so each \$ref resolves', () {
    final writer = JsonSchemaWriter(refPrefix: '#/components/schemas/');
    expect(writer.schema(MapOf<Object?>(_tree()).describe()), {'type': 'object', 'additionalProperties': treeSchema});
    expect(writer.definitions, {'Tree': treeSchema});
  });

  test('OpenAPI can give its own prefix for each \$ref', () {
    final writer = JsonSchemaWriter(refPrefix: '#/components/schemas/');
    expect(writer.schema(Price.contract.describe()), {r'$ref': '#/components/schemas/Price'});
    expect(writer.definitions.keys, ['Price']);
  });
}

Checked<Object> _empty(ObjectReader f) => f.build(Object.new);

/// A tree of lists with no name: each item is a list of the same shape.
Schema<List<Object?>> _tree() => const Many<Object?>(Lazy(_tree, name: 'Tree', maxDepth: 4));

Checked<Object> _amount(ObjectReader f) {
  final value = f.required('value', const Integer());
  return f.build(() => value.value);
}

/// An object with two groups that share the key `currency`.
Checked<Object?> _readGroups(ObjectReader f) {
  final amount = f.patch('amount', const Integer(), clearable: true);
  final currency = f.patch('currency', const TextRule(), clearable: true);
  final rate = f.patch('rate', const Number(), clearable: true);
  f
    ..together(const ['amount', 'currency'])
    ..together(const ['currency', 'rate']);
  return f.build(() => (amount.value, currency.value, rate.value));
}
