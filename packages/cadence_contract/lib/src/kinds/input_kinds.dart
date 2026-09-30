part of '../issue_kind.dart';

/// The type of a value in a request or a response.
enum DataType {
  /// A text value.
  string('string'),

  /// A number without a fraction.
  integer('integer'),

  /// A number that can have a fraction.
  number('number'),

  /// `true` or `false`.
  boolean('boolean'),

  /// An object or a map.
  object('object'),

  /// A list.
  array('array'),

  /// A byte string. Only CBOR has this type.
  bytes('bytes'),

  /// The value `null`.
  nullValue('null')
  ;

  const DataType(this.wireName);

  /// The name of the type in the params, for example `null` for [nullValue].
  final String wireName;
}

/// What a [Bound] measures.
enum Measure {
  /// The number of characters in a text.
  length,

  /// The value of a number.
  value,

  /// The number of items in a list or of keys in a map.
  items,

  /// The number of bytes.
  bytes,

  /// The number of decimal places.
  scale,

  /// The number of pixels of an image.
  pixels,
}

/// A limit that a value does not obey.
final class Bound {
  /// Makes a limit of [limit] for the [measure].
  ///
  /// If [inclusive] is `true`, the limit itself is a correct value.
  const Bound({required this.measure, required this.limit, this.inclusive = true});

  /// What the limit measures.
  final Measure measure;

  /// The limit.
  final num limit;

  /// Whether the limit itself is a correct value.
  final bool inclusive;

  /// The params of the limit: `measure`, `limit` and `inclusive`.
  Map<String, Object?> get params => {'measure': measure.name, 'limit': limit, 'inclusive': inclusive};

  @override
  String toString() => 'Bound(${measure.name}, $limit${inclusive ? '' : ', exclusive'})';
}

/// The format that a text must have.
///
/// Use the constants for the built-in formats. Use [Format.pattern] for a format of the app, for example a product
/// id.
final class Format {
  const Format._(this.name) : isPattern = false;

  /// Makes the format of the app with the name [name], for example `product id`.
  const Format.pattern(this.name) : isPattern = true;

  /// An email address.
  static const email = Format._('email');

  /// A UUID.
  static const uuid = Format._('uuid');

  /// A URI.
  static const uri = Format._('uri');

  /// An RFC 3339 date and time.
  static const timestamp = Format._('timestamp');

  /// An RFC 3339 date without a time.
  static const date = Format._('date');

  /// A decimal number in a text.
  static const decimal = Format._('decimal');

  /// Bytes in a base64url text.
  static const base64url = Format._('base64url');

  /// An API version: a number such as `2`, or a date such as `2026-12-01`.
  static const apiVersion = Format._('api_version');

  /// The name of the format.
  final String name;

  /// Whether the app gives this format. If `false`, the format is built in.
  final bool isPattern;

  /// The params of the format: `format`, and the `name` of a format of the app.
  Map<String, Object?> get params => isPattern ? {'format': 'pattern', 'name': name} : {'format': name};

  @override
  bool operator ==(Object other) => other is Format && other.name == name && other.isPattern == isPattern;

  @override
  int get hashCode => Object.hash(name, isPattern);

  @override
  String toString() => isPattern ? 'Format.pattern($name)' : 'Format.$name';
}

/// The base of the kinds for a value that does not obey its schema. All have the status 400 and the source body.
sealed class _InputKind extends IssueKind {
  const _InputKind();

  @override
  IssueSource get defaultSource => IssueSource.body;
}

/// A value that must be present is absent.
final class Required extends _InputKind {
  /// Makes the kind.
  const Required();

  /// The public description of this kind.
  static const info = IssueInfo<Required>('cadence.required', status: 400);

  @override
  IssueInfo<Required> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

/// An object has a field that its schema does not know.
final class UnknownField extends _InputKind {
  /// Makes the kind for the field [name].
  const UnknownField(this.name);

  /// The public description of this kind.
  static const info = IssueInfo<UnknownField>('cadence.unknown_field', status: 400);

  /// The name of the unknown field.
  final String name;

  @override
  IssueInfo<UnknownField> get descriptor => info;

  @override
  Map<String, Object?> get params => {'name': name};
}

/// A value has the wrong type, for example a text where the schema needs a number.
final class TypeMismatch extends _InputKind {
  /// Makes the kind for a value of the type [received] where the schema needs [expected].
  const TypeMismatch({required this.expected, required this.received});

  /// The public description of this kind.
  static const info = IssueInfo<TypeMismatch>('cadence.type_mismatch', status: 400);

  /// The type that the schema needs.
  final DataType expected;

  /// The type of the value that the caller sent.
  final DataType received;

  @override
  IssueInfo<TypeMismatch> get descriptor => info;

  @override
  Map<String, Object?> get params => {'expected': expected.wireName, 'received': received.wireName};
}

/// A value is `null`, but the schema does not allow `null`.
final class NullNotAllowed extends _InputKind {
  /// Makes the kind.
  const NullNotAllowed();

  /// The public description of this kind.
  static const info = IssueInfo<NullNotAllowed>('cadence.null_not_allowed', status: 400);

  @override
  IssueInfo<NullNotAllowed> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

/// A value is smaller than the lower [bound].
final class TooSmall extends _InputKind {
  /// Makes the kind for the lower limit [bound].
  const TooSmall(this.bound);

  /// The public description of this kind.
  static const info = IssueInfo<TooSmall>('cadence.too_small', status: 400);

  /// The lower limit.
  final Bound bound;

  @override
  IssueInfo<TooSmall> get descriptor => info;

  @override
  Map<String, Object?> get params => bound.params;
}

/// A value is larger than the upper [bound].
final class TooLarge extends _InputKind {
  /// Makes the kind for the upper limit [bound].
  const TooLarge(this.bound);

  /// The public description of this kind.
  static const info = IssueInfo<TooLarge>('cadence.too_large', status: 400);

  /// The upper limit.
  final Bound bound;

  @override
  IssueInfo<TooLarge> get descriptor => info;

  @override
  Map<String, Object?> get params => bound.params;
}

/// A number is not a multiple of [step].
final class NotMultipleOf extends _InputKind {
  /// Makes the kind for the step [step].
  const NotMultipleOf(this.step);

  /// The public description of this kind.
  static const info = IssueInfo<NotMultipleOf>('cadence.not_multiple_of', status: 400);

  /// The number that the value must be a multiple of.
  final num step;

  @override
  IssueInfo<NotMultipleOf> get descriptor => info;

  @override
  Map<String, Object?> get params => {'step': step};
}

/// A text does not have the [format] that the schema needs.
final class InvalidFormat extends _InputKind {
  /// Makes the kind for the format [format].
  const InvalidFormat(this.format);

  /// The public description of this kind.
  static const info = IssueInfo<InvalidFormat>('cadence.invalid_format', status: 400);

  /// The format that the schema needs.
  final Format format;

  @override
  IssueInfo<InvalidFormat> get descriptor => info;

  @override
  Map<String, Object?> get params => format.params;
}

/// A value is not one of the [allowed] values.
///
/// A union also gives this kind when the value of its discriminator is not known.
final class NotOneOf extends _InputKind {
  /// Makes the kind for the values [allowed].
  const NotOneOf(this.allowed);

  /// The public description of this kind.
  static const info = IssueInfo<NotOneOf>('cadence.not_one_of', status: 400);

  /// The correct values.
  final List<Object?> allowed;

  @override
  IssueInfo<NotOneOf> get descriptor => info;

  @override
  Map<String, Object?> get params => {'allowed': allowed};
}

/// No variant of a union accepts the value. The `causes` of the issue have the issues of each variant.
///
/// A union tries each variant only when it has no [discriminator] value and the contract tells it to try.
final class NoVariantMatched extends _InputKind {
  /// Makes the kind. [discriminator] is the name of the discriminator field, if the union has one.
  const NoVariantMatched([this.discriminator]);

  /// The public description of this kind.
  static const info = IssueInfo<NoVariantMatched>('cadence.no_variant_matched', status: 400);

  /// The name of the discriminator field, or `null` if the union has no discriminator.
  final String? discriminator;

  @override
  IssueInfo<NoVariantMatched> get descriptor => info;

  @override
  Map<String, Object?> get params => {'discriminator': ?discriminator};
}

/// An item of a list is the same as an item before it, but the list needs unique items.
final class DuplicateItem extends _InputKind {
  /// Makes the kind for an item that is the same as the item at [index].
  ///
  /// If the list compares the items by one field, [by] is the name of that field.
  const DuplicateItem(this.index, {this.by});

  /// The public description of this kind.
  static const info = IssueInfo<DuplicateItem>('cadence.duplicate_item', status: 400);

  /// The index of the first item with the same value.
  final int index;

  /// The field that the list compares, or `null` if the list compares the full items.
  final String? by;

  @override
  IssueInfo<DuplicateItem> get descriptor => info;

  @override
  Map<String, Object?> get params => {'index': index, 'by': ?by};
}

/// Two or more fields do not agree with a [rule] between them. For example, `endsAt` is before `startsAt`.
final class Inconsistent extends _InputKind {
  /// Makes the kind for the [fields] and the name of the [rule].
  const Inconsistent(this.fields, this.rule);

  /// The public description of this kind.
  static const info = IssueInfo<Inconsistent>('cadence.inconsistent', status: 400);

  /// The names of the fields that the rule reads.
  final List<String> fields;

  /// The name of the rule, for example `endsAfterStart`.
  final String rule;

  @override
  IssueInfo<Inconsistent> get descriptor => info;

  @override
  Map<String, Object?> get params => {'fields': fields, 'rule': rule};
}

/// The sniffed media type of a file is not one of the [allowed] types.
///
/// The sniffed type comes from the first bytes of the file. It does not come from the type that the client declared.
final class FileTypeNotAllowed extends _InputKind {
  /// Makes the kind for the sniffed type [received] and the [allowed] types.
  const FileTypeNotAllowed(this.received, this.allowed);

  /// The public description of this kind.
  static const info = IssueInfo<FileTypeNotAllowed>('cadence.file_type_not_allowed', status: 400);

  /// The sniffed media type of the file.
  final String received;

  /// The media types that the rule accepts.
  final List<String> allowed;

  @override
  IssueInfo<FileTypeNotAllowed> get descriptor => info;

  @override
  Map<String, Object?> get params => {'received': received, 'allowed': allowed};
}

/// The media type that the client declared for a file does not agree with the sniffed type.
final class FileTypeMismatch extends _InputKind {
  /// Makes the kind for the [declared] type and the [sniffed] type.
  const FileTypeMismatch({required this.declared, required this.sniffed});

  /// The public description of this kind.
  static const info = IssueInfo<FileTypeMismatch>('cadence.file_type_mismatch', status: 400);

  /// The media type that the client declared.
  final String declared;

  /// The media type that the first bytes of the file show.
  final String sniffed;

  @override
  IssueInfo<FileTypeMismatch> get descriptor => info;

  @override
  Map<String, Object?> get params => {'declared': declared, 'sniffed': sniffed};
}

/// A file must be an image, but the rule cannot read the width and the height of the image.
final class InvalidImage extends _InputKind {
  /// Makes the kind.
  const InvalidImage();

  /// The public description of this kind.
  static const info = IssueInfo<InvalidImage>('cadence.invalid_image', status: 400);

  @override
  IssueInfo<InvalidImage> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

/// The value is nested deeper than the limit, for example a recursive contract or the decoded Data of a body.
final class TooDeep extends _InputKind {
  /// Makes the kind for the maximum depth [limit].
  const TooDeep(this.limit);

  /// The public description of this kind.
  static const info = IssueInfo<TooDeep>('cadence.too_deep', status: 400);

  /// The maximum depth.
  final int limit;

  @override
  IssueInfo<TooDeep> get descriptor => info;

  @override
  Map<String, Object?> get params => {'limit': limit};
}

/// The parse found more issues than the limit, and stopped. The issues before this one are the first that it found.
final class TooManyIssues extends _InputKind {
  /// Makes the kind for the maximum number of issues [limit].
  const TooManyIssues(this.limit);

  /// The public description of this kind.
  static const info = IssueInfo<TooManyIssues>('cadence.too_many_issues', status: 400);

  /// The maximum number of issues.
  final int limit;

  @override
  IssueInfo<TooManyIssues> get descriptor => info;

  @override
  Map<String, Object?> get params => {'limit': limit};
}
