// Annotated classes with keys and wire names that need escapes in a Dart string. The file `escaped_keys.g.dart` is
// the output of build_runner. Run `dart run build_runner build` in this package to write it again.
import 'package:cadence_contract/cadence_contract.dart';

part 'escaped_keys.g.dart';

/// A kind with a wire name that has a quote.
enum Mark {
  /// The wire name has a quote.
  @WireName("it's")
  quoted,

  /// The wire name has a `$`.
  @WireName(r'$dollar')
  dollar,
}

/// A link in a body, with JSON keys that start with `$`.
@IncomingBody(name: 'IncomingLink')
final class IncomingLink with _$IncomingLinkMembers {
  /// Makes the link.
  const IncomingLink({required this.ref, required this.schema, required this.quote, required this.mark});

  /// The contract.
  static const contract = _$IncomingLinkContract;

  /// The reference.
  @WireKey(r'$ref')
  @Rule(TextRule())
  final String ref;

  /// The schema.
  @WireKey(r'$schema')
  @Rule(TextRule())
  final String schema;

  // This comment has the old form, so that a test reads it.
  // ignore: slash_for_doc_comments
  /**
   * A key with a quote
   * and a backslash.
   */
  @WireKey(r"it's\here")
  @Rule(TextRule())
  final String quote;

  // ignore: slash_for_doc_comments
  /** The mark. */
  final Mark mark;
}

/// A link in a response, with the same keys.
@OutgoingContract(name: 'OutgoingLink')
final class OutgoingLink with _$OutgoingLinkMembers {
  /// Makes the link.
  const OutgoingLink({required this.ref, required this.mark});

  /// The contract.
  static const contract = _$OutgoingLinkContract;

  /// The reference.
  @WireKey(r'$ref')
  @Rule(TextRule())
  final String ref;

  /// The mark.
  final Mark mark;
}
