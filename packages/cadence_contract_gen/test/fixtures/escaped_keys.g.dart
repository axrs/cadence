// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'escaped_keys.dart';

/// The contract `IncomingLink` of [IncomingLink].
const _$IncomingLinkContract = Contract<IncomingLink>(
  name: 'IncomingLink',
  schema: ObjectRule(_$IncomingLinkRead),
  toData: _$IncomingLinkToData,
);

Checked<IncomingLink> _$IncomingLinkRead(ObjectReader f) {
  final ref = f.required('\$ref', const Described(TextRule(), 'The reference.'));
  final schema = f.required('\$schema', const Described(TextRule(), 'The schema.'));
  final quote = f.required('it\'s\\here', const Described(TextRule(), 'A key with a quote and a backslash.'));
  final mark = f.required('mark', const Described(Choice(Mark.values, wire: _$MarkWireName), 'The mark.'));
  return f.build(() => IncomingLink(ref: ref.value, schema: schema.value, quote: quote.value, mark: mark.value));
}

Object? _$IncomingLinkToData(IncomingLink value) => {
  '\$ref': value.ref,
  '\$schema': value.schema,
  'it\'s\\here': value.quote,
  'mark': _$MarkWireName(value.mark),
};

/// The members of [IncomingLink]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingLinkMembers {
  /// The value as a [IncomingLink]. Only [IncomingLink] mixes in this mixin.
  IncomingLink get _$value => this as IncomingLink;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingLink &&
          other.ref == _$value.ref &&
          other.schema == _$value.schema &&
          other.quote == _$value.quote &&
          other.mark == _$value.mark;

  @override
  int get hashCode => Object.hashAll([_$value.ref, _$value.schema, _$value.quote, _$value.mark]);

  @override
  String toString() =>
      'IncomingLink(ref: ${_$value.ref}, schema: ${_$value.schema}, quote: ${_$value.quote}, mark: ${_$value.mark})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingLink copyWith({
    String? ref,
    String? schema,
    String? quote,
    Mark? mark,
  }) => IncomingLink(
    ref: ref ?? _$value.ref,
    schema: schema ?? _$value.schema,
    quote: quote ?? _$value.quote,
    mark: mark ?? _$value.mark,
  );
}

/// The contract `OutgoingLink` of [OutgoingLink].
const _$OutgoingLinkContract = Contract<OutgoingLink>(
  name: 'OutgoingLink',
  schema: ObjectRule(_$OutgoingLinkRead),
  toData: _$OutgoingLinkToData,
);

Checked<OutgoingLink> _$OutgoingLinkRead(ObjectReader f) {
  final ref = f.required('\$ref', const Described(TextRule(), 'The reference.'));
  final mark = f.required('mark', const Described(Choice(Mark.values, wire: _$MarkWireName), 'The mark.'));
  return f.build(() => OutgoingLink(ref: ref.value, mark: mark.value));
}

Object? _$OutgoingLinkToData(OutgoingLink value) => {
  '\$ref': value.ref,
  'mark': _$MarkWireName(value.mark),
};

/// The members of [OutgoingLink]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$OutgoingLinkMembers {
  /// The value as a [OutgoingLink]. Only [OutgoingLink] mixes in this mixin.
  OutgoingLink get _$value => this as OutgoingLink;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is OutgoingLink && other.ref == _$value.ref && other.mark == _$value.mark;

  @override
  int get hashCode => Object.hashAll([_$value.ref, _$value.mark]);

  @override
  String toString() => 'OutgoingLink(ref: ${_$value.ref}, mark: ${_$value.mark})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  OutgoingLink copyWith({
    String? ref,
    Mark? mark,
  }) => OutgoingLink(
    ref: ref ?? _$value.ref,
    mark: mark ?? _$value.mark,
  );
}

/// Gives the wire name of a value of [Mark].
String _$MarkWireName(Mark value) => switch (value) {
  Mark.quoted => 'it\'s',
  Mark.dollar => '\$dollar',
};
