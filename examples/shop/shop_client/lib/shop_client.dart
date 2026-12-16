/// A Dart client of the shop service.
///
/// The files that end in `.responses.g.dart` come from the builder `client_responses` of `cadence_contract_gen`. The
/// builder reads the endpoints of `shop_contracts`, and writes the results in this package. Thus `shop_contracts` and
/// the server do not depend on `cadence_treble`. Do not change the files by hand.
library;

export 'products/create_product.responses.g.dart';
export 'products/get_product.responses.g.dart';
