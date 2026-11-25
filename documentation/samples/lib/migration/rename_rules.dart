/// The rules of the samples of the guide to moving contracts to the generator.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The rules of a request that renames a note. Each rule is `const`, so that an annotation can use it.
abstract final class RenameRules {
  /// The id of a note.
  static const noteId = TextRule(maxLength: 64, pattern: r'^nte_[0-9]+$', patternName: 'note_id');

  /// The title of a note.
  static const title = TextRule(trim: true, minLength: 1, maxLength: 80);
}
