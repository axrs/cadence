/// The annotations for the contract generator.
///
/// These classes are declarations only. The generator reads them in a later phase. Until then, they have no effect.
library;

import 'checked.dart';
import 'request/request_contract.dart';
import 'rules/union.dart';
import 'schema.dart';

/// Marks a nullable field of an incoming contract that must be present.
///
/// The key must be in the object, but its value can be `null`. Without this annotation, an incoming `T?` field can
/// be absent. The generator reads the field with `ObjectReader.nullable`.
///
/// ```dart
/// @Present() final IncomingAddress? billing;   // null means "the same as shipping"
/// ```
final class Present {
  /// Makes the annotation.
  const Present();
}

/// Marks a field of an incoming request that comes from the cookie [name].
///
/// The generator reads the field with `RequestReader.cookie`. The name is not `Cookie`, because that name is common
/// in other packages.
///
/// ```dart
/// @CookieParam('session') final String? session;
/// ```
final class CookieParam {
  /// Makes the annotation for the cookie [name].
  const CookieParam(this.name);

  /// The name of the cookie.
  final String name;
}

/// Marks an `IssueKind` class with its [code] and its [status].
///
/// The generator writes the `static const info` of the class, and its `fromParams` function. The name is not
/// `Issue`, because `Issue` is a class of this package.
///
/// ```dart
/// @IssueCode('shop.sku_taken', status: 409)
/// final class SkuTaken extends IssueKind { … }
/// ```
final class IssueCode {
  /// Makes the annotation for the [code] with the [status].
  const IssueCode(this.code, {required this.status});

  /// The code of the issue, for example `shop.sku_taken`. The code has the prefix of the app.
  final String code;

  /// The HTTP status that the kind gives.
  final int status;
}

/// Marks a class that is a whole incoming request: its path, query, header, cookie and body fields.
///
/// The generator writes the `RequestContract` with the [name], and the `toRequest` function of the client.
///
/// ```dart
/// @IncomingRequest(name: 'IncomingGetProduct', body: BodyRule.none)
/// final class IncomingGetProduct { … }
/// ```
final class IncomingRequest {
  /// Makes the annotation for the request contract [name].
  const IncomingRequest({required this.name, this.body = BodyRule.none});

  /// The name of the request contract, for example `IncomingGetProduct`.
  final String name;

  /// Whether the request has a body.
  final BodyRule body;
}

/// Marks a class that is an object in the body of an incoming request.
///
/// The generator writes a `Contract` with the [name]. If [strict] is `true`, an unknown key is an `UnknownField`
/// issue. Set [strict] to `false` for a payload that you do not control, for example the event of a webhook.
///
/// ```dart
/// @IncomingBody(name: 'IncomingCreateProductBody')
/// final class IncomingCreateProductBody { … }
/// ```
final class IncomingBody {
  /// Makes the annotation for the contract [name].
  const IncomingBody({required this.name, this.strict = true});

  /// The name of the contract, for example `IncomingCreateProductBody`.
  final String name;

  /// Whether an unknown key is an issue.
  final bool strict;
}

/// Marks a class that the app gives in a response, or in an event.
///
/// The generator writes a `Contract` with the [name]. Each key is in the Data, also a key with the value `null`.
/// The API versions are on the endpoints, not on the contract.
///
/// ```dart
/// @OutgoingContract(name: 'OutgoingProduct')
/// final class OutgoingProduct { … }
/// ```
final class OutgoingContract {
  /// Makes the annotation for the contract [name].
  const OutgoingContract({required this.name});

  /// The name of the contract, for example `OutgoingProduct`.
  final String name;
}

/// Marks a class that is one row of the table [table]. Use it only in the service package.
///
/// The generator writes a flat `Contract` with the [name]. An unknown column is not an issue.
///
/// ```dart
/// @RowContract(name: 'ProductRow', table: 'products')
/// final class ProductRow { … }
/// ```
final class RowContract {
  /// Makes the annotation for the contract [name] of the [table].
  const RowContract({required this.name, required this.table});

  /// The name of the contract, for example `ProductRow`.
  final String name;

  /// The name of the table, for example `products`.
  final String table;
}

/// Marks a `sealed` class that is a discriminated union. Mark each subclass with [Variant].
///
/// The generator writes a `Union` rule. The name is not `Union`, because `Union` is the rule.
///
/// - [discriminator]: the name of the field that tells the variant, for example `type`.
/// - [unknown]: makes a value for a discriminator that is not a variant. If it is `null`, the issue is `NotOneOf`.
/// - [onVariantFailure]: what to give for a known variant that does not parse.
/// - [fallback]: what to do if the discriminator is not in the object.
///
/// ```dart
/// @UnionContract(discriminator: 'type')
/// sealed class IncomingPaymentMethod { … }
/// ```
final class UnionContract {
  /// Makes the annotation for the field [discriminator].
  const UnionContract({
    required this.discriminator,
    this.unknown,
    this.onVariantFailure,
    this.fallback = UnionFallback.none,
  });

  /// The name of the field that tells the variant.
  final String discriminator;

  /// Makes a value for a discriminator that is not a variant, or `null`.
  final Object? Function(String type, Map<String, Object?> data)? unknown;

  /// What to give for a known variant that does not parse, or `null` to give the issues of the variant.
  final VariantFailure<Object?>? onVariantFailure;

  /// What to do if the discriminator is not in the object.
  final UnionFallback fallback;
}

/// Marks a subclass of a [UnionContract] class with the value [type] of the discriminator.
///
/// ```dart
/// @Variant('card') final class CardPayment extends IncomingPaymentMethod { … }
/// ```
final class Variant {
  /// Makes the annotation for the value [type].
  const Variant(this.type);

  /// The value of the discriminator for this variant, for example `card`.
  final String type;
}

/// Adds a rule across fields to a contract class. The [rule] gets the parsed object.
///
/// Give a static function of the class. The generator calls it after each field parsed.
///
/// ```dart
/// @Check(IncomingAddress.postcodeMatchesCountry)
/// ```
final class Check {
  /// Makes the annotation for the [rule].
  const Check(this.rule);

  /// The rule, a `Checked<void> Function(T)` for the class `T`.
  final Checked<void> Function(Never value) rule;
}

/// Requires the [fields] of an incoming body together, for example an amount and its currency.
///
/// The generator calls `ObjectReader.together` with the keys of the fields. Give the names of the Dart fields. A
/// class can have more than one group.
///
/// ```dart
/// @Together(['amount', 'currency'])
/// ```
final class Together {
  /// Makes the annotation for the group of [fields].
  const Together(this.fields);

  /// The names of the Dart fields of the group.
  final List<String> fields;
}

/// Marks a field of an incoming request that comes from the path parameter [name].
final class Path {
  /// Makes the annotation for the path parameter [name].
  const Path(this.name);

  /// The name of the parameter in the path template, for example `productId`.
  final String name;
}

/// Marks a field of an incoming request that comes from the query parameter [name].
///
/// If [csv] is `true`, one value can have more items, with a comma between them, for example `?include=a,b`.
final class Query {
  /// Makes the annotation for the query parameter [name].
  const Query(this.name, {this.csv = false});

  /// The name of the query parameter, for example `include`.
  final String name;

  /// Whether one value can have more items with a comma between them.
  final bool csv;
}

/// Marks a field of an incoming request that comes from the header [name].
final class Header {
  /// Makes the annotation for the header [name].
  const Header(this.name);

  /// The name of the header, for example `if-match`.
  final String name;
}

/// Marks the field of an incoming request that is its body.
final class Body {
  /// Makes the annotation.
  const Body();
}

/// Gives the key of a field in the Data, if the key is not the name of the field.
///
/// The name is not `Key`, because Flutter has a `Key` class.
///
/// ```dart
/// @WireKey('updated_at') final DateTime updatedAt;
/// ```
final class WireKey {
  /// Makes the annotation for the [key].
  const WireKey(this.key);

  /// The key in the Data, for example `updated_at`.
  final String key;
}

/// Gives the `const` rule of a field. The rule narrows the rule that the generator finds from the Dart type.
///
/// ```dart
/// @Rule(ProductRules.name) final String name;
/// ```
final class Rule {
  /// Makes the annotation for the [rule].
  const Rule(this.rule);

  /// The rule of the field.
  final Schema<Object?> rule;
}

/// Gives the value of an incoming field if its key is not in the Data.
///
/// ```dart
/// @Default(<ProductInclude>{}) final Set<ProductInclude> include;
/// ```
final class Default {
  /// Makes the annotation for the [value].
  const Default(this.value);

  /// The value if the key is not there.
  final Object? value;
}

/// Gives the text of an enum value in the Data, if the text is not the name of the value.
///
/// ```dart
/// enum Availability { @WireName('in_stock') inStock, … }
/// ```
final class WireName {
  /// Makes the annotation for the [name].
  const WireName(this.name);

  /// The text in the Data, for example `in_stock`.
  final String name;
}

/// Marks a field with a sensitive value. The logs, the traces and `toString` do not show the value.
final class Sensitive {
  /// Makes the annotation.
  const Sensitive();
}

/// Marks a field that is in the API from the version [version].
///
/// ```dart
/// @Since('2026-12') final String? subtitle;
/// ```
final class Since {
  /// Makes the annotation for the [version].
  const Since(this.version);

  /// The first API version that has the field, for example `2026-12` or `2`.
  final String version;
}
