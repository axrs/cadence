/// The bodies of the showcase: a message and a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// A short text that a route gives back.
final class OutgoingMessage {
  /// Makes the message.
  const OutgoingMessage(this.message);

  /// The text.
  final String message;

  /// The contract of the message.
  static const contract = Contract<OutgoingMessage>(
    name: 'OutgoingMessage',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<OutgoingMessage> _read(ObjectReader f) {
    final message = f.required('message', const TextRule());
    return f.build(() => OutgoingMessage(message.value));
  }

  static Object? _toData(OutgoingMessage value) => {'message': value.message};
}

/// A note that a client sends: a title of 1 to 40 characters.
final class IncomingNote {
  /// Makes the note.
  const IncomingNote(this.title);

  /// The title of the note.
  final String title;

  /// The rule of the body.
  static const rule = ObjectRule(_read);

  static Checked<IncomingNote> _read(ObjectReader f) {
    final title = f.required('title', const TextRule(minLength: 1, maxLength: 40));
    return f.build(() => IncomingNote(title.value));
  }
}
