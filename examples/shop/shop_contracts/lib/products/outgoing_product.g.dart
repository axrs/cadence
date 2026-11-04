// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'outgoing_product.dart';

/// The contract `OutgoingImage` of [OutgoingImage].
const _$OutgoingImageContract = Contract<OutgoingImage>(
  name: 'OutgoingImage',
  schema: ObjectRule(_$OutgoingImageRead),
  toData: _$OutgoingImageToData,
);

Checked<OutgoingImage> _$OutgoingImageRead(ObjectReader f) {
  final url = f.required(
    'url',
    const Described(TextRule.uri(schemes: {'https'}, maxLength: 2048), 'The HTTPS address of the image.'),
  );
  final alt = f.nullable(
    'alt',
    const Described(TextRule(maxLength: 300), 'The text that describes the image, or `null`.'),
  );
  return f.build(() => OutgoingImage(url: url.value, alt: alt.value));
}

Object? _$OutgoingImageToData(OutgoingImage value) => {
  'url': value.url,
  'alt': value.alt,
};

/// The members of [OutgoingImage]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$OutgoingImageMembers {
  /// The value as a [OutgoingImage]. Only [OutgoingImage] mixes in this mixin.
  OutgoingImage get _$value => this as OutgoingImage;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is OutgoingImage && other.url == _$value.url && other.alt == _$value.alt;

  @override
  int get hashCode => Object.hashAll([_$value.url, _$value.alt]);

  @override
  String toString() => 'OutgoingImage(url: ${_$value.url}, alt: ${_$value.alt})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  OutgoingImage copyWith({
    String? url,
    Object? alt = _$keep,
  }) => OutgoingImage(
    url: url ?? _$value.url,
    alt: identical(alt, _$keep) ? _$value.alt : alt as String?,
  );
}

/// The default value of a nullable parameter of `copyWith`: keep the value of the field.
const Object _$keep = Object();
