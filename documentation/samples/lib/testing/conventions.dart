/// The samples of the guide to convention checks and coverage.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

// #docregion app
/// A request to save a card. The token is a secret: no log and no trace gets it.
typedef IncomingAddCard = ({String cardToken, String label});

Checked<IncomingAddCard> _readCard(ObjectReader f) {
  final token = f.required('cardToken', const SensitiveField(TextRule(minLength: 16, maxLength: 64)));
  final label = f.required('label', const TextRule(minLength: 1, maxLength: 40));
  return f.build(() => (cardToken: token(), label: label()));
}

Checked<IncomingAddCard> _readAddCard(RequestReader r) {
  final body = r.body(const ObjectRule<IncomingAddCard>(_readCard));
  return r.build(() => body());
}

/// `POST /cards`: saves a card. A retry with the same key gets the same answer.
const addCard = Endpoint<IncomingAddCard>.post(
  '/cards',
  name: 'AddCard',
  incoming: RequestContract(name: 'IncomingAddCard', read: _readAddCard, body: BodyRule.required),
  authentication: Authentication.required,
  idempotency: Idempotency.required(retention: Duration(hours: 24)),
  responses: {204: ResponseSpec.empty()},
  issues: {Conflict.info},
);

/// Saves the label of the card. A label that is there already gives `409`.
final class AddCardHandler extends ActionHandler<IncomingAddCard> {
  /// Makes the handler.
  const AddCardHandler(this.labels);

  /// The labels of the saved cards.
  final Set<String> labels;

  @override
  Future<Reply> handle(IncomingAddCard incoming, RequestContext ctx) async =>
      labels.add(incoming.label) ? const Reply.noContent() : Reply.fail(const Conflict(reason: 'label_taken'));
}

/// The routes of the sample.
const cardRoutes = <Route<Object?, Set<String>>>[Route<IncomingAddCard, Set<String>>.of(addCard, AddCardHandler.new)];
// #enddocregion app
