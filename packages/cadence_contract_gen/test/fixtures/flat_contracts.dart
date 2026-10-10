// The annotated classes that the generator reads in the tests. The file `flat_contracts.g.dart` is the output of
// build_runner. Run `dart run build_runner build` in this package to write it again.
import 'package:cadence_contract/cadence_contract.dart';

part 'flat_contracts.g.dart';

/// The rules of the fixtures.
abstract final class NoteRules {
  /// The rule of a title.
  static const title = TextRule(trim: true, minLength: 1, maxLength: 100);
}

/// A price in a response, with a wire key and a nullable field.
@OutgoingContract(name: 'OutgoingPrice')
final class OutgoingPrice with _$OutgoingPriceMembers {
  /// Makes the price.
  const OutgoingPrice({required this.amount, required this.currency, required this.note, required this.count});

  /// The contract.
  static const contract = _$OutgoingPriceContract;

  /// The amount.
  @Rule(TextRule(pattern: r'^\d+\.\d{2}$', patternName: 'amount'))
  final String amount;

  /// The currency.
  @WireKey('currency_code')
  @Rule(TextRule(minLength: 3, maxLength: 3))
  final String currency;

  /// A note, or `null`.
  @Rule(NoteRules.title)
  final String? note;

  /// The count.
  @Rule(Integer(min: 0))
  final int count;
}

/// The body of a request, with each kind of incoming field and a rule across fields.
@IncomingBody(name: 'IncomingNote')
@Check(IncomingNote.quantityFitsTitle)
final class IncomingNote with _$IncomingNoteMembers {
  /// Makes the note.
  const IncomingNote(this.title, {required this.quantity, required this.parent, required this.comment, this.secret});

  /// The contract.
  static const contract = _$IncomingNoteContract;

  /// The title.
  @Rule(NoteRules.title)
  final String title;

  /// The quantity. The default is 1.
  @Rule(Integer(min: 1, max: 99))
  @Default(1)
  final int quantity;

  /// The parent. The key must be present, and the value can be `null`.
  @Present()
  @Rule(TextRule())
  final String? parent;

  /// A comment. The key can be absent.
  @Rule(TextRule(maxLength: 500))
  final String? comment;

  /// A secret value.
  @Sensitive()
  @Rule(TextRule())
  final String? secret;

  /// The quantity must not be larger than the length of the title.
  static Checked<void> quantityFitsTitle(IncomingNote note) => note.quantity <= note.title.length
      ? Checked.ok
      : Fail(Issues.single(TooLarge(Bound(measure: Measure.value, limit: note.title.length))));
}

/// The event of a webhook. An unknown key is not an issue.
@IncomingBody(name: 'IncomingPing', strict: false)
final class IncomingPing {
  /// Makes the event.
  const IncomingPing({required this.id, required this.live});

  /// The contract.
  static const contract = _$IncomingPingContract;

  /// The id.
  @Rule(TextRule())
  final String id;

  /// Whether the event is live.
  @Rule(Flag())
  final bool live;
}

/// A row of the table `prices`.
@RowContract(name: 'PriceRow', table: 'prices')
final class PriceRow {
  /// Makes the row.
  const PriceRow({required this.id, required this.priceMinor, required this.ratio});

  /// The contract.
  static const contract = _$PriceRowContract;

  /// The id.
  @Rule(TextRule())
  final String id;

  /// The price in minor units.
  @WireKey('price_minor')
  @Rule(Integer(min: 0))
  final int priceMinor;

  /// The ratio, or `null`.
  @Rule(Number())
  final double? ratio;
}

/// A request with each part.
@IncomingRequest(name: 'IncomingUpdateNote', body: BodyRule.required)
final class IncomingUpdateNote with _$IncomingUpdateNoteMembers {
  /// Makes the request.
  const IncomingUpdateNote({
    required this.noteId,
    required this.limit,
    required this.search,
    required this.ifMatch,
    required this.session,
    required this.body,
  });

  /// The contract.
  static const contract = _$IncomingUpdateNoteContract;

  /// The note.
  @Path('noteId')
  @Rule(TextRule())
  final String noteId;

  /// The limit. The default is 20.
  @Query('limit')
  @Rule(Integer(min: 1, max: 100))
  @Default(20)
  final int limit;

  /// A search text, or `null`.
  @Query('q')
  @Rule(TextRule())
  final String? search;

  /// The value of `If-Match`, or `null`.
  @Header('if-match')
  @Rule(TextRule())
  final String? ifMatch;

  /// The session cookie, or `null`.
  @CookieParam('session')
  @Rule(TextRule())
  final String? session;

  /// The body.
  @Body()
  @Rule(MapOf(TextRule()))
  final Map<String, String> body;
}

/// A request with no fields. The generated values are `const`.
@IncomingRequest(name: 'IncomingHealth')
final class IncomingHealth {
  /// Makes the request.
  const IncomingHealth();

  /// The contract of the request.
  static const contract = _$IncomingHealthContract;
}
