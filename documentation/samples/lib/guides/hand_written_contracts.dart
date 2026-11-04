/// The hand-written twin of `OutgoingNote`, for the guide to generated contracts.
///
/// The contract gives the same Data and the same description as the generated contract.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'generated_contracts.dart';

// #docregion twin
/// A note in a response, with a hand-written contract.
final class HandWrittenNote {
  /// Makes the note.
  const HandWrittenNote({required this.id, required this.title, required this.colour, required this.createdAt});

  /// The public id of the note.
  final String id;

  /// The title of the note.
  final String title;

  /// The colour of the note.
  final NoteColour colour;

  /// The time when the service made the note.
  final DateTime createdAt;

  /// The contract of the note. It has the same name and the same keys as `OutgoingNote.contract`.
  static const contract = Contract<HandWrittenNote>(name: 'OutgoingNote', schema: ObjectRule(_read), toData: _toData);

  static const _colour = Choice<NoteColour>(NoteColour.values, wire: _wireName);

  static String _wireName(NoteColour colour) => switch (colour) {
    .yellow => 'light_yellow',
    .blue => 'blue',
  };

  static Checked<HandWrittenNote> _read(ObjectReader f) {
    final id = f.required('id', const Described(NoteRules.id, 'The public id of the note.'));
    final title = f.required('title', const Described(NoteRules.title, 'The title of the note.'));
    final colour = f.required('colour', const Described(_colour, 'The colour of the note.'));
    final createdAt = f.required(
      'created_at',
      const Described(Timestamp(), 'The time when the service made the note.'),
    );
    return f.build(
      () => HandWrittenNote(id: id.value, title: title.value, colour: colour.value, createdAt: createdAt.value),
    );
  }

  static Object? _toData(HandWrittenNote note) => {
    'id': note.id,
    'title': note.title,
    'colour': _wireName(note.colour),
    'created_at': DataTimestamp(note.createdAt),
  };
}
// #enddocregion twin
