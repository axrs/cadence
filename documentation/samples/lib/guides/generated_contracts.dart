/// The samples of the guide to generated contracts.
///
/// Each class has an annotation. `build_runner` writes `generated_contracts.g.dart` from the annotations.
library;

import 'package:cadence_contract/cadence_contract.dart';

part 'generated_contracts.g.dart';

// #docregion rules
/// The rules of a note. Each rule is `const`, so that an annotation can use it.
abstract final class NoteRules {
  /// The title of a note.
  static const title = TextRule(trim: true, minLength: 1, maxLength: 80);

  /// The public id of a note.
  static const id = TextRule(maxLength: 64, pattern: r'^n_[a-z0-9]+$', patternName: 'note id');
}
// #enddocregion rules

// #docregion enum
/// The colour of a note.
enum NoteColour {
  /// The default colour. Its text in the Data is `light_yellow`.
  @WireName('light_yellow')
  yellow,

  /// A blue note.
  blue,
}
// #enddocregion enum

// #docregion body
/// The body of a request that makes a note.
@IncomingBody(name: 'IncomingCreateNoteBody')
final class IncomingCreateNoteBody with _$IncomingCreateNoteBodyMembers {
  /// Makes the body.
  const IncomingCreateNoteBody({required this.title, this.colour = NoteColour.yellow, this.pinned});

  /// The title of the note.
  @Rule(NoteRules.title)
  final String title;

  /// The colour of the note. If the key is not there, the note is yellow.
  @Default(NoteColour.yellow)
  final NoteColour colour;

  /// Whether the note stays at the top. The key can be absent.
  final bool? pinned;

  /// The contract of the body.
  static const contract = _$IncomingCreateNoteBodyContract;
}
// #enddocregion body

// #docregion request
/// A request that makes a note in a board.
@IncomingRequest(name: 'IncomingCreateNote', body: .required)
final class IncomingCreateNote with _$IncomingCreateNoteMembers {
  /// Makes the request.
  const IncomingCreateNote({required this.boardId, required this.dryRun, required this.body});

  /// The id of the board, from the path.
  @Path('boardId')
  @Rule(TextRule(minLength: 1))
  final String boardId;

  /// If `true`, the service checks the note and does not keep it.
  @Query('dry_run')
  @Default(false)
  final bool dryRun;

  /// The note.
  @Body()
  final IncomingCreateNoteBody body;

  /// The contract of the request.
  static const contract = _$IncomingCreateNoteContract;
}
// #enddocregion request

// #docregion body-only
/// The request of an endpoint that reads only a body. Its value is the body, an `IncomingCreateNoteBody`.
const incomingCreateInboxNote = RequestContract.body(IncomingCreateNoteBody.contract, name: 'IncomingCreateInboxNote');
// #enddocregion body-only

// #docregion outgoing
/// A note in a response.
@OutgoingContract(name: 'OutgoingNote')
final class OutgoingNote with _$OutgoingNoteMembers {
  /// Makes the note.
  const OutgoingNote({required this.id, required this.title, required this.colour, required this.createdAt});

  /// The public id of the note.
  @Rule(NoteRules.id)
  final String id;

  /// The title of the note.
  @Rule(NoteRules.title)
  final String title;

  /// The colour of the note.
  final NoteColour colour;

  /// The time when the service made the note.
  @WireKey('created_at')
  final DateTime createdAt;

  /// The contract of the note.
  static const contract = _$OutgoingNoteContract;
}
// #enddocregion outgoing

// #docregion patch
/// A change to a note, as a JSON merge patch. The latitude and the longitude come together.
@IncomingBody(name: 'IncomingNoteChange')
@Together(['latitude', 'longitude'])
final class IncomingNoteChange with _$IncomingNoteChangeMembers {
  /// Makes the change. Each field is absent if you do not give it.
  const IncomingNoteChange({
    this.title = const Patch.absent(),
    this.colour = const Patch.absent(),
    this.latitude = const Patch.absent(),
    this.longitude = const Patch.absent(),
  });

  /// The new title. A note must have a title, so `null` is an issue.
  @Rule(NoteRules.title)
  final Patch<String> title;

  /// The new colour. `null` clears it.
  final Patch<NoteColour?> colour;

  /// The new latitude. `null` clears it.
  @Rule(Number(min: -90, max: 90))
  final Patch<double?> latitude;

  /// The new longitude. `null` clears it.
  @Rule(Number(min: -180, max: 180))
  final Patch<double?> longitude;

  /// The contract of the change.
  static const contract = _$IncomingNoteChangeContract;
}
// #enddocregion patch
