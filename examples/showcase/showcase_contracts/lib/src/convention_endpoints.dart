/// The endpoints of the conventions: idempotency, pages and rate limits.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'messages.dart';

Checked<void> _readNothing(RequestReader r) => r.build(() {});

Checked<IncomingNote> _readNote(RequestReader r) {
  final note = r.body(IncomingNote.rule);
  return r.build(() => note());
}

/// The sorts of the list of colours.
enum ColourSort {
  /// By the name of the colour.
  name,
}

/// A request for a page of colours.
typedef ColourPage = PageRequest<ColourSort>;

Checked<ColourPage> _readColourPage(RequestReader r) {
  final page = r.page(const Paging.cursor(sorts: ColourSort.values, defaultSort: 'name', tieBreaker: 'name', limit: 3));
  return r.build(() => page());
}

Object? _colourData(String colour) => colour;

/// The contract of a colour: its name.
const colourContract = Contract<String>(name: 'OutgoingColour', schema: TextRule(), toData: _colourData);

/// `POST /conventions/orders`: an order that a client can send again with the same `Idempotency-Key`.
///
/// The second request gets the stored response. The same key with an other body gives `422`. A request with no key
/// gives `400`. The caller must sign in.
const postOrder = Endpoint<IncomingNote>.post(
  '/conventions/orders',
  name: 'PostOrder',
  incoming: RequestContract<IncomingNote>(name: 'IncomingPostOrder', read: _readNote, body: BodyRule.required),
  authentication: Authentication.required,
  idempotency: Idempotency.required(),
  responses: {
    201: ResponseSpec.of(OutgoingMessage.contract, headers: {'location'}),
  },
);

/// `GET /conventions/colours`: the colours, three on each page, sorted by name.
final listColours = Endpoint<ColourPage>.get(
  '/conventions/colours',
  name: 'ListColours',
  incoming: const RequestContract<ColourPage>(name: 'IncomingListColours', read: _readColourPage),
  authentication: Authentication.none,
  responses: {200: ResponseSpec.page(colourContract)},
);

/// `GET /conventions/limited`: two requests in each minute for each IP address, then `429`.
const getLimited = Endpoint<void>.get(
  '/conventions/limited',
  name: 'GetLimited',
  incoming: RequestContract<void>(name: 'IncomingNothing', read: _readNothing),
  authentication: Authentication.none,
  rateLimits: [RateLimit.perIp(2, per: Duration(minutes: 1), name: 'per-ip')],
  responses: {200: ResponseSpec.of(OutgoingMessage.contract)},
);

/// Each endpoint of the conventions.
final conventionEndpoints = <Endpoint<Object?>>[postOrder, listColours, getLimited];
