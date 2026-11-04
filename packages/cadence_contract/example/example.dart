/// An example of `cadence_contract`: a contract reads the data of a client, and gives each issue at once.
///
/// Run it with `dart run example/example.dart`.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// A new note, as a client sends it in the body of a request.
final class IncomingNote {
  /// Makes the note.
  const IncomingNote({required this.text, required this.tags});

  /// The text, with no spaces at the start and the end.
  final String text;

  /// The tags, each one time.
  final List<String> tags;

  /// The rule of the note. A rule is `const`, so a server and a client can share it.
  static const schema = ObjectRule<IncomingNote>(_read);

  static Checked<IncomingNote> _read(ObjectReader f) {
    final text = f.required('text', const TextRule(trim: true, minLength: 1, maxLength: 280));
    final tags = f.withDefault('tags', const Many(TextRule(maxLength: 20), maxItems: 5, unique: true), <String>[]);
    return f.build(() => IncomingNote(text: text.value, tags: tags.value));
  }
}

/// Reads the [data] with the rule of [IncomingNote], and gives the note or each issue as text.
String describe(Object? data) => switch (IncomingNote.schema.parse(data)) {
  Pass(:final value) => 'note "${value.text}" with the tags ${value.tags}',
  Fail(:final issues) => [for (final issue in issues) '${issue.code} at ${issue.pointer ?? 'the root'}'].join(', '),
};

void main() {
  print(
    describe({
      'text': '  Buy milk ',
      'tags': ['home'],
    }),
  );
  print(
    describe({
      'text': '',
      'tags': ['a', 'a'],
      'colour': 'red',
    }),
  );
}
