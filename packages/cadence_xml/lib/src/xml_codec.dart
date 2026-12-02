/// The XML codec.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:xml/xml.dart';

/// The codec for `application/xml`.
///
/// Each body has the shape of RFC 9457 appendix B, in the root element `<data>`:
///
/// * A map gives one child element for each key, with the key as its name.
/// * A list gives one `<i>` element for each item.
/// * A `null` gives an element with `xsi:nil="true"`.
/// * An empty text, an empty list and an empty map give an element with no content.
/// * A `DataTimestamp` gives an RFC 3339 text, a `DataBytes` a base64url text, and a `DataDecimal` its text, as in
///   JSON. A number and a `bool` give their text.
///
/// A key that is not an XML name, that starts with `xml`, or that is `i` gives the element `<entry key="…">`. The
/// [decode] method reads such an element back as the key of its attribute. An `<entry>` with no `key` attribute is
/// the key `entry`.
///
/// XML 1.0 cannot hold these characters, also not as a character reference:
///
/// - a control character, except a tab, a line feed and a carriage return;
/// - a surrogate with no pair;
/// - U+FFFE or U+FFFF.
/// The [encode] method writes U+FFFD in place of each.
/// Thus the XML text of such a value is not the same as the stored value. The other codecs keep the value.
///
/// XML has no types. Thus [decode] gives texts, lists, maps and `null` only, and [textOnly] is `true`. The engine
/// parses the Data with `Coercion.fromText`, so `"12"` can become a number, and an empty text an empty list.
///
/// An element with more than [maxKeysPerObject] child elements that are not all `<i>` gives `TooLarge`. The
/// decoder counts the children before it builds the map.
///
/// A problem has the root `<problem>` in the namespace [problemNamespace], as in RFC 9457 appendix B. Its `issues`
/// are `<i>` elements.
final class XmlCodec implements ProblemCodec {
  /// Makes the codec. The decoder reads a maximum of [maxNodes] elements in one body, and a maximum of
  /// [maxKeysPerObject] keys in one map.
  const XmlCodec({this.maxNodes = defaultMaxNodes, this.maxKeysPerObject = defaultMaxKeysPerObject});

  /// The default of [maxNodes].
  static const defaultMaxNodes = Codec.defaultMaxNodes;

  /// The default of [maxKeysPerObject].
  static const defaultMaxKeysPerObject = Codec.defaultMaxKeysPerObject;

  /// The maximum number of elements in one body.
  ///
  /// The parser makes an object for each element before a rule examines the limits of a list or a map. Thus a small
  /// body of many empty elements can use much memory. The codec counts the start tags before the parse, and above
  /// the limit [decode] gives `TooLarge`. Make the limit larger if the app reads large bodies of many elements.
  final int maxNodes;

  /// The maximum number of keys in one map: the child elements of an element that are not all `<i>`.
  ///
  /// The hash of a `String` has no seed in the Dart VM. The decoder uses `SeededHash` for the keys of a map, and
  /// this limit keeps each map small. Above it, [decode] gives `TooLarge`. If you make `RequestLimits.keysPerObject`
  /// larger, make this limit larger too.
  final int maxKeysPerObject;

  /// The maximum depth of elements that [decode] reads.
  static const maxDepth = Codec.maxDepth;

  /// The namespace of the root `<problem>` (RFC 9457 appendix B).
  static const problemNamespace = 'urn:ietf:rfc:7807';

  /// The namespace of the attribute `xsi:nil`.
  static const xsiNamespace = 'http://www.w3.org/2001/XMLSchema-instance';

  static const _xml = MediaType('application', 'xml');

  @override
  MediaType get mediaType => _xml;

  @override
  Set<MediaType> get accepts => _accepts;

  static final _accepts = Set.unmodifiable({
    _xml,
    const MediaType('text', 'xml'),
    const MediaType('application', '*+xml'),
  });

  /// `application/problem+xml` (RFC 9457).
  @override
  MediaType get problemType => const .new('application', 'problem+xml');

  @override
  bool get canDecode => true;

  @override
  bool get canEncode => true;

  /// Always `true`. Each value in an XML body is a text.
  @override
  bool get textOnly => true;

  @override
  Checked<Object?> decode(Uint8List bytes, {String? charset, Map<String, String> parameters = const {}}) {
    if (charset != null && !const {'utf-8', 'utf8'}.contains(charset.toLowerCase())) {
      return Fail(Issues.single(const Malformed('xml')));
    }
    if (_startTags(maxNodes, bytes) > maxNodes) {
      return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: maxNodes))));
    }
    try {
      final document = XmlDocument.parse(utf8.decode(bytes));
      // A DTD can declare entities. Refuse it, so that no entity expands.
      if (document.doctypeElement != null) throw const _Malformed();
      return Pass(_value(document.rootElement, 0));
    } on _TooManyKeys {
      return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: maxKeysPerObject))));
    } on XmlParserException catch (error) {
      return Fail(Issues.single(Malformed('xml', offset: error.position)));
    } on Object {
      // Bytes that are not UTF-8, mixed content, or a structure that is too deep.
      return Fail(Issues.single(const Malformed('xml')));
    }
  }

  /// Counts the start tags in [bytes]: each `<` before the first byte of a name. Stops after [limit] + 1 tags.
  ///
  /// An end tag (`</`), a comment, a DTD (`<!`) and an instruction (`<?`) do not count. A `<` in a CDATA section can
  /// count, so the count can be larger than the true count, but it is never smaller.
  static int _startTags(int limit, Uint8List bytes) {
    var count = 0;
    for (var i = 0; i + 1 < bytes.length && count <= limit; i++) {
      // The loop keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      if (bytes[i] != 0x3C) continue;
      // The loop keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      final next = bytes[i + 1];
      final letter = (next | 0x20) >= 0x61 && (next | 0x20) <= 0x7A;
      if (letter || next == 0x5F || next == 0x3A || next >= 0x80) count++;
    }
    return count;
  }

  /// Gives the Data of [element], at the [depth].
  Object? _value(XmlElement element, int depth) {
    if (depth > maxDepth) throw const _Malformed();
    // The value of `xsi:nil` is an `xs:boolean`. Thus `1` also means true.
    if (element.getAttribute('nil', namespace: xsiNamespace)?.trim() case 'true' || '1') return null;
    final children = element.childElements.toList();
    if (children.isEmpty) return element.innerText;
    // Mixed content: a text next to elements.
    for (final node in element.children) {
      if (node is XmlText && node.value.trim().isNotEmpty || node is XmlCDATA) throw const _Malformed();
    }
    if (children.every((child) => child.localName == 'i')) {
      return [for (final child in children) _value(child, depth + 1)];
    }
    return _map(children, depth);
  }

  /// Gives the map of the [children] of an element at the [depth].
  ///
  /// The map uses `SeededHash`, because the client chooses the keys. If there are more than [maxKeysPerObject]
  /// children, throws [_TooManyKeys] before the map is built.
  Map<String, Object?> _map(List<XmlElement> children, int depth) {
    if (children.length > maxKeysPerObject) throw const _TooManyKeys();
    final map = SeededHash.textMap<Object?>();
    for (final child in children) {
      final key = switch (child.localName) {
        'entry' => child.getAttribute('key') ?? 'entry',
        final name => name,
      };
      if (map.containsKey(key)) throw const _Malformed();
      map[key] = _value(child, depth + 1);
    }
    return map;
  }

  @override
  Checked<EncodedBody> encode(Object? data) => _encode('data', data);

  /// Writes the problem [data] in the root `<problem>`, in the namespace [problemNamespace].
  @override
  Checked<EncodedBody> encodeProblem(Object? data) =>
      _encode('problem', data, attributes: const {'xmlns': problemNamespace});

  /// Writes [data] in the root element [root], with the attributes [attributes] on the root.
  Checked<EncodedBody> _encode(String root, Object? data, {Map<String, String> attributes = const {}}) {
    final writer = _Writer();
    if (UnwritableValue.guard(() => writer.element(root, data)) case Fail(:final issues)) return Fail(issues);
    final rootAttributes = {
      ...attributes,
      if (writer.hasNil) 'xmlns:xsi': xsiNamespace,
    };
    final text = writer.text.toString();
    final open = '<$root';
    final head = [
      open,
      for (final MapEntry(:key, :value) in rootAttributes.entries) ' $key="${_escape(value, attribute: true)}"',
    ].join();
    final body = '<?xml version="1.0" encoding="UTF-8"?>$head${text.substring(open.length)}';
    return Pass(EncodedBody.bytes(utf8.encode(body), contentType: '$mediaType', fixesMediaType: true));
  }
}

final _name = RegExp(r'^[A-Za-z_][A-Za-z0-9._-]*$');

// The characters that XML 1.0 does not allow. These are the control characters except tab, line feed and carriage
// return. They are also a surrogate that has no pair, and U+FFFE and U+FFFF.
final _notXml = RegExp(
  '[\u0000-\u0008\u000B\u000C\u000E-\u001F￾￿]|[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]',
);

String _escape(String text, {bool attribute = false}) {
  final escaped = text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
  if (!attribute) return escaped.replaceAll('\r', '&#13;');
  // A parser changes a tab and a line break in an attribute to a space. A character reference keeps them.
  return escaped.replaceAll('"', '&quot;').replaceAll('\t', '&#9;').replaceAll('\n', '&#10;').replaceAll('\r', '&#13;');
}

/// Gives [text] with U+FFFD in place of each character that XML 1.0 does not allow.
String _xmlText(String text) => text.replaceAll(_notXml, '\uFFFD');

/// Writes Data as XML elements.
final class _Writer {
  final text = StringBuffer();
  var hasNil = false;

  /// The location of the value that the writer writes now, for the message of an error.
  final path = ValuePath();

  /// Writes [value] in an element. The [name] is the start tag, with its attributes. The [end] is the name of the
  /// end tag, if it is not the same as [name].
  void element(String name, Object? value, {String? end}) {
    final close = end ?? name;
    switch (value) {
      case null:
        hasNil = true;
        text.write('<$name xsi:nil="true"/>');
      case List<Object?>(isEmpty: true) || Map<String, Object?>(isEmpty: true):
        text.write('<$name/>');
      case List<Object?>():
        text.write('<$name>');
        items(value);
        text.write('</$close>');
      case Map<String, Object?>():
        text.write('<$name>');
        value.forEach(entry);
        text.write('</$close>');
      default:
        final scalar = _xmlText(_scalar(path, value));
        text.write(scalar.isEmpty ? '<$name/>' : '<$name>${_escape(scalar)}</$close>');
    }
  }

  /// Writes each item of the [list] in an element `i`.
  void items(List<Object?> list) {
    for (var i = 0; i < list.length; i++) {
      child(i, 'i', list[i]);
    }
  }

  /// Writes the [value] of the [key] of a map in an element.
  ///
  /// If the key is not an XML name, or it is reserved, writes the key in the attribute of an `<entry>`.
  void entry(String key, Object? value) {
    if (!_name.hasMatch(key) || key.toLowerCase().startsWith('xml') || key == 'i') {
      child(key, 'entry key="${_escape(_xmlText(key), attribute: true)}"', value, end: 'entry');
    } else {
      child(key, key, value);
    }
  }

  /// Writes the child [value] at the list index or map key [segment], in an element. See [element] for [name] and
  /// [end].
  void child(Object segment, String name, Object? value, {String? end}) {
    path.enter(segment);
    element(name, value, end: end);
    path.leave();
  }

  static String _scalar(ValuePath path, Object? value) => switch (value) {
    String() => value,
    final bool flag => '$flag',
    final int number => '$number',
    final BigInt number => '$number',
    double(isFinite: true) => '$value',
    _ => dataText(value) ?? (throw UnwritableValue(value, at: path.pointer, format: 'XML')),
  };
}

/// Bytes that are not a correct XML body.
// The codec catches this exception. It does not leave the codec.
// ignore: prefer-public-exception-classes
final class _Malformed implements Exception {
  const _Malformed();

  @override
  String toString() => '_Malformed: the XML is not correct';
}

/// A map has more keys than the limit of the codec.
// The codec catches this exception. It does not leave the codec.
// ignore: prefer-public-exception-classes
final class _TooManyKeys implements Exception {
  const _TooManyKeys();

  @override
  String toString() => '_TooManyKeys: an object has more keys than the limit of the codec';
}
