/// The same contracts after the move to the generator.
///
/// The names of the contracts and the keys do not change, so a client sees no difference.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'rename_rules.dart';

part 'to_generator_after.g.dart';

// #docregion body
/// The body of a request that renames a note.
@IncomingBody(name: 'IncomingRenameBody')
final class IncomingRenameBody {
  /// Makes the body.
  const IncomingRenameBody({required this.title});

  /// The new title of the note.
  @Rule(RenameRules.title)
  final String title;

  /// The contract of the body.
  static const contract = _$IncomingRenameBodyContract;
}
// #enddocregion body

// #docregion request
/// A request that renames a note.
@IncomingRequest(name: 'IncomingRenameNote', body: BodyRule.required)
final class IncomingRenameNote {
  /// Makes the request.
  const IncomingRenameNote({required this.noteId, required this.notify, required this.body});

  /// The id of the note, from the path.
  @Path('noteId')
  @Rule(RenameRules.noteId)
  final String noteId;

  /// Whether to tell the other users of the note.
  @Query('notify')
  @Default(false)
  final bool notify;

  /// The new title.
  @Body()
  final IncomingRenameBody body;

  /// The contract of the request.
  static const contract = _$IncomingRenameNoteContract;
}
// #enddocregion request
