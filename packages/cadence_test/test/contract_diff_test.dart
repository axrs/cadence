import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The description of a field of the [type] with the [constraints].
Map<String, Object?> field(String type, [Map<String, Object?> constraints = const {}]) => {
  'type': type,
  if (constraints.isNotEmpty) 'constraints': constraints,
};

/// An object with the [fields]. The [required] keys default to all keys.
Map<String, Object?> object(Map<String, Object?> fields, {List<String>? required}) => {
  'type': 'object',
  'constraints': {
    'required': required ?? [...fields.keys],
  },
  'children': fields,
};

/// A snapshot with one endpoint, `Save`. Its request body is [incoming], and its `200` body is [outgoing].
Map<String, Object?> snapshot({
  Map<String, Object?> incoming = const {},
  Map<String, Object?> outgoing = const {},
  List<String>? incomingRequired,
  String path = '/notes',
}) => {
  'Save': {
    'method': 'POST',
    'path': path,
    'incoming': {
      'name': 'IncomingSave',
      'type': 'request',
      'constraints': {'body': 'required'},
      'children': {'body': object(incoming, required: incomingRequired)},
    },
    'responses': {
      '200': {'body': object(outgoing)},
    },
  },
};

final title = field('string', {'maxLength': 20});
final status = field('string', {
  'enum': ['open', 'done'],
});
final base = snapshot(incoming: {'title': title, 'status': status}, outgoing: {'title': title, 'status': status});

/// Each change from [base] to [after], as the pointer without `/Save` and `true` if the change is breaking.
List<(String, bool)> changes(Map<String, Object?> after) =>
    between(base, after).map((change) => (change.$1.substring(5), change.$2)).toList();

const inBody = '/incoming/children/body';
const outBody = '/responses/200/body';

/// The changes from [before] to [after], each as its pointer and whether it is breaking.
List<(String, bool)> between(Map<String, Object?> before, Map<String, Object?> after) =>
    ContractDiff.of(before, after).changes.map((change) => (change.pointer, change.breaking)).toList();

/// A union `pet` with a discriminator `kind` and a variant for each of [kinds].
Map<String, Object?> pet(List<String> kinds) => {
  'type': 'union',
  'constraints': {'discriminator': 'kind'},
  'children': {
    for (final kind in kinds) kind: object({'name': title}),
  },
};

/// A snapshot with the union [pet] of [kinds] in the incoming and in the outgoing body.
Map<String, Object?> petSnapshot(List<String> kinds) =>
    snapshot(incoming: {'pet': pet(kinds)}, outgoing: {'pet': pet(kinds)});

void main() {
  test('the same snapshot has no changes', () {
    final copy = snapshot(incoming: {'title': title, 'status': status}, outgoing: {'title': title, 'status': status});
    expect(ContractDiff.of(base, base).isEmpty, isTrue);
    expect(ContractDiff.of(base, copy).isEmpty, isTrue);
  });

  group('the fields of a selection', () {
    Map<String, Object?> selecting(List<String> paths) => {
      'Save': {...base['Save']! as Map<String, Object?>, 'fields': paths},
    };
    final both = selecting(['name', 'price']);
    final one = selecting(['name']);

    for (final (name, before, after, breaking) in [
      ('a selection in place of no selection', base, one, false),
      ('no selection in place of a selection', one, base, true),
      ('more fields', one, both, false),
      ('a lost field', both, one, true),
    ]) {
      test('$name is ${breaking ? '' : 'not '}breaking', () {
        expect(between(before, after), [('/Save/fields', breaking)]);
      });
    }
  });

  group('the media types of a body', () {
    Map<String, Object?> consuming(List<String> types) => {
      'Save': {...base['Save']! as Map<String, Object?>, 'consumes': types},
    };
    final both = consuming(['application/json', 'application/merge-patch+json']);
    final one = consuming(['application/json']);

    for (final (name, before, after, breaking) in [
      ('a list of fewer types in place of the default', base, one, true),
      ('the default in place of a list', one, base, false),
      ('more media types', one, both, false),
      ('fewer media types', both, one, true),
    ]) {
      test('$name is ${breaking ? '' : 'not '}breaking', () {
        expect(between(before, after), [('/Save/consumes', breaking)]);
      });
    }
  });

  group('incoming', () {
    test('a new optional field is not breaking', () {
      final after = snapshot(
        incoming: {'title': title, 'status': status, 'note': field('string')},
        incomingRequired: ['title', 'status'],
        outgoing: {'title': title, 'status': status},
      );
      expect(changes(after), [('$inBody/children/note', false)]);
    });

    test('a new required field is breaking', () {
      final after = snapshot(
        incoming: {'title': title, 'status': status, 'note': field('string')},
        outgoing: {'title': title, 'status': status},
      );
      expect(changes(after), [('$inBody/constraints/required', true), ('$inBody/children/note', false)]);
    });

    test('a wider bound is not breaking, and a tighter bound or a new bound is breaking', () {
      Map<String, Object?> withTitle(Map<String, Object?> constraints) => snapshot(
        incoming: {'title': field('string', constraints), 'status': status},
        outgoing: {'title': title, 'status': status},
      );
      expect(changes(withTitle({'maxLength': 40})), [('$inBody/children/title/constraints/maxLength', false)]);
      expect(changes(withTitle({'maxLength': 10})), [('$inBody/children/title/constraints/maxLength', true)]);
      expect(changes(withTitle({'maxLength': 20, 'minLength': 1})), [
        ('$inBody/children/title/constraints/minLength', true),
      ]);
      expect(changes(withTitle({})), [('$inBody/children/title/constraints/maxLength', false)]);
    });

    test('a new enum value is not breaking, and an enum value that is gone is breaking', () {
      Map<String, Object?> withStatus(List<String> values) => snapshot(
        incoming: {
          'title': title,
          'status': field('string', {'enum': values}),
        },
        outgoing: {'title': title, 'status': status},
      );
      expect(changes(withStatus(['open', 'done', 'late'])).single.$2, isFalse);
      expect(changes(withStatus(['open'])).single.$2, isTrue);
    });

    test('a field that is gone, or a field that does not accept null, is breaking', () {
      final after = snapshot(
        incoming: {
          'title': field('string', {'maxLength': 20, 'nullable': true}),
        },
        incomingRequired: ['title'],
        outgoing: {'title': title, 'status': status},
      );
      expect(changes(after), [
        ('$inBody/constraints/required', false),
        ('$inBody/children/title/constraints/nullable', false),
        ('$inBody/children/status', true),
      ]);
    });
  });

  group('outgoing', () {
    Map<String, Object?> withOutgoing(Map<String, Object?> fields) =>
        snapshot(incoming: {'title': title, 'status': status}, outgoing: fields);

    test('a new field is not breaking', () {
      expect(changes(withOutgoing({'title': title, 'status': status, 'at': field('string')})), [
        ('$outBody/constraints/required', false),
        ('$outBody/children/at', false),
      ]);
    });

    test('a field that is gone, or a renamed field, is breaking', () {
      expect(changes(withOutgoing({'title': title})), [
        ('$outBody/constraints/required', true),
        ('$outBody/children/status', true),
      ]);
      expect(changes(withOutgoing({'title': title, 'state': status})), contains(('$outBody/children/status', true)));
    });

    test('a field that can be null is breaking', () {
      final after = withOutgoing({
        'title': field('string', {'maxLength': 20, 'nullable': true}),
        'status': status,
      });
      expect(changes(after), [('$outBody/children/title/constraints/nullable', true)]);
    });

    test('a new enum value is breaking, and a wider bound is breaking', () {
      final after = withOutgoing({
        'title': field('string', {'maxLength': 40}),
        'status': field('string', {
          'enum': ['open', 'done', 'late'],
        }),
      });
      expect(changes(after), [
        ('$outBody/children/title/constraints/maxLength', true),
        ('$outBody/children/status/constraints/enum', true),
      ]);
    });
  });

  group('endpoints and documentation', () {
    final both = {...base, 'List': base['Save']};

    test('a new endpoint is not breaking', () {
      expect(between(base, both), [('/List', false)]);
    });

    test('an endpoint that is gone is breaking', () {
      expect(ContractDiff.of(both, base).breaking.single.pointer, '/List');
    });

    test('a changed path is breaking, and the change gives the reason', () {
      final change = ContractDiff.of(
        base,
        snapshot(
          path: '/memos',
          incoming: {'title': title, 'status': status},
          outgoing: {'title': title, 'status': status},
        ),
      ).changes.single;
      expect(change.toString(), 'changed /Save/path: "/notes" became "/memos" (the route changed)');
    });

    test('a description or an example is not breaking, and a pattern that the diff cannot judge is breaking', () {
      final after = snapshot(
        incoming: {
          'title': {...title, 'description': 'The title'},
          'status': status,
        },
        outgoing: {
          'title': field('string', {'maxLength': 20, 'pattern': '^[a-z]+\$'}),
          'status': status,
        },
      );
      expect(changes(after), [
        ('$inBody/children/title/description', false),
        ('$outBody/children/title/constraints/pattern', true),
      ]);
    });
  });

  group('events', () {
    Map<String, Object?> withEvent(Map<String, Object?> fields, {List<String>? required}) => {
      ...base,
      eventsKey: {'NoteSaved': object(fields, required: required)},
    };
    final event = withEvent({'title': title});

    List<(String, bool)> eventChanges(Map<String, Object?> after) => between(event, after);

    final other = {
      ...base,
      eventsKey: {
        'NoteSaved': object({'title': title}),
        'NoteDeleted': object({'title': title}),
      },
    };

    test('the first event is not breaking', () {
      expect(between(base, event), [('/@events', false)]);
    });

    test('a new event is not breaking', () {
      expect(ContractDiff.of(event, other).changes.single.breaking, isFalse);
    });

    test('an event that is gone is breaking', () {
      expect(ContractDiff.of(other, event).changes.single.breaking, isTrue);
    });

    test('a field that is not required is not breaking', () {
      expect(eventChanges(withEvent({'title': title, 'note': title}, required: ['title'])), [
        ('/@events/NoteSaved/children/note', false),
      ]);
    });

    test('a new required field is breaking: a stored event does not have it', () {
      final diff = ContractDiff.of(event, withEvent({'title': title, 'note': title}));
      expect(diff.isBreaking, isTrue);
      expect(diff.breaking.single.pointer, '/@events/NoteSaved/constraints/required');
      expect(diff.breaking.single.reason, contains('stored events do not parse'));
    });

    test('a field that is gone is breaking: consumers of the event read it', () {
      final changes = ContractDiff.of(withEvent({'title': title, 'note': title}), event).changes;
      expect(changes.map((c) => c.breaking), everyElement(isTrue));
    });
  });

  group('a new variant of a union', () {
    final changes = ContractDiff.of(petSnapshot(['cat']), petSnapshot(['cat', 'dog'])).changes;
    bool? breakingAt(String pointer) =>
        changes.where((change) => change.pointer.substring(5) == pointer).singleOrNull?.breaking;

    test('is breaking in an outgoing union', () {
      expect(breakingAt('$outBody/children/pet/children/dog'), isTrue);
    });

    test('is not breaking in an incoming union', () {
      expect(breakingAt('$inBody/children/pet/children/dog'), isFalse);
    });

    test('is the only change', () {
      expect(changes, hasLength(2));
    });
  });
}
