/// The rule for a discriminated union.
library;

import 'dart:async';

import '../checked.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issue_path.dart';
import '../issues.dart';
import '../schema.dart';
import 'rule_support.dart';

/// What a [Union] does if the discriminator is not in the object.
enum UnionFallback {
  /// Give a `Required` issue at the discriminator. Use this for your own incoming contracts.
  none,

  /// Try each variant in sequence, and use the first that passes.
  ///
  /// If no variant passes, the issue is `NoVariantMatched`, with the issues of each variant in its causes. A cause
  /// does not keep its own causes. Use this only for data that you do not control, for example the payloads of an
  /// upstream service.
  ///
  /// In one parse, the union parses each object one time only, so a recursive union takes linear time.
  tryEach,
}

/// What a lenient [Union] gives for a known variant that does not parse.
final class VariantFailure<T> {
  /// Gives the value that [keep] makes, and not a `Fail`.
  ///
  /// The function gets the discriminator, the object and the issues of the variant.
  const VariantFailure.keep(this.keep);

  /// Makes the value for a variant that does not parse.
  final T Function(String type, Map<String, Object?> data, Issues issues) keep;
}

/// A rule for an object whose field [discriminator] tells which of the [variants] parses it.
///
/// The variant gets the object without the discriminator. The issues of the variant have paths relative to the
/// object, so a pointer follows the JSON, for example `/payment/terms`.
///
/// If the discriminator is not known, the rule does not examine the other fields:
///
/// * If the discriminator is not in the object, the issue is `Required` at the discriminator. With
///   [UnionFallback.tryEach], the rule tries each variant.
/// * If the discriminator is not a text, the issue is `TypeMismatch` at the discriminator.
/// * If the discriminator is a text that is not a variant, the issue is `NotOneOf`. If [unknown] has a value, the
///   result is the value that [unknown] makes.
///
/// ```dart
/// static const payment = Union<IncomingPaymentMethod>('type', {'card': cardSchema, 'invoice': invoiceSchema});
/// ```
final class Union<T> extends Schema<T> {
  /// Makes a rule for the [variants], by the value of the field [discriminator].
  const Union(
    this.discriminator,
    this.variants, {
    this.unknown,
    this.onVariantFailure,
    this.fallback = UnionFallback.none,
    this.description,
  });

  /// The name of the field that tells the variant, for example `type`.
  final String discriminator;

  /// The rule of each variant, by the value of the discriminator.
  final Map<String, Schema<T>> variants;

  /// Makes a value for a discriminator that is not a variant, or `null` to give a `NotOneOf` issue.
  ///
  /// The function gets the discriminator and the full object.
  final T Function(String type, Map<String, Object?> data)? unknown;

  /// What to give for a known variant that does not parse, or `null` to give the issues of the variant.
  final VariantFailure<T>? onVariantFailure;

  /// What to do if the discriminator is not in the object.
  final UnionFallback fallback;

  /// A description for people, or `null`.
  final String? description;

  @override
  Checked<T> check(ParseContext context, Object? data) {
    if (data is! Map<String, Object?>) return mismatch(.object, data);
    if (!data.containsKey(discriminator)) return _withoutType(context, data);
    final type = data[discriminator];
    if (type is! String) {
      return Fail(mismatch<T>(.string, type).issues.prefixed(FieldKey(discriminator)));
    }
    final variant = variants[type];
    if (variant == null) return _unknownType(type, data);
    final fields = {...data}..remove(discriminator);
    return switch (variant.parse(fields, context: context)) {
      Fail(:final issues) when onVariantFailure != null => Pass(onVariantFailure!.keep(type, data, issues)),
      final result => result,
    };
  }

  /// Parses the [data] that has no discriminator, as the [fallback] tells.
  Checked<T> _withoutType(ParseContext context, Map<String, Object?> data) => switch (fallback) {
    .none => Fail(Issues.single(const Required(), at: IssuePath([FieldKey(discriminator)]))),
    .tryEach => _tryEach(context, data),
  };

  /// Gives the value of [unknown] for the [type] that is not a variant, or a `Fail` with `NotOneOf`.
  Checked<T> _unknownType(String type, Map<String, Object?> data) {
    if (unknown case final unknown?) return Pass(unknown(type, data));
    final issue = Issue(
      NotOneOf(variants.keys.toList()),
      at: IssuePath([FieldKey(discriminator)]),
      received: Recorded(type),
    );
    return Fail(Issues.of(issue));
  }

  Checked<T> _tryEach(ParseContext context, Map<String, Object?> data) {
    // Each variant parses the same nested objects again. In a recursive union, this makes the time exponential. Thus
    // the outer union keeps each result for the time of its parse, and a nested union uses the kept result.
    if (Zone.current[_tried] case final Map<Record, Object> tried) {
      final key = (data, this, context.depth, context.coercion, context.policy, context.ignoreUnknownFields);
      // The map keeps the records of each union. The key is one of these records.
      // ignore: avoid-collection-methods-with-unrelated-types
      return switch (tried[key]) {
        final Checked<T> kept => kept,
        // The map keeps the records of each union. The key is one of these records.
        // ignore: avoid-collection-methods-with-unrelated-types
        _ => tried[key] = _tryEachVariant(context, data),
      };
    }
    return runZoned(() => _tryEach(context, data), zoneValues: {_tried: <Record, Object>{}});
  }

  Checked<T> _tryEachVariant(ParseContext context, Map<String, Object?> data) {
    final causes = <Issue>[];
    for (final variant in variants.values) {
      switch (variant.parse(data, context: context)) {
        case Pass(:final value):
          return Pass(value);
        case Fail(:final issues):
          // A cause does not keep its own causes. Else the causes of a recursive union make a tree with an
          // exponential size.
          causes.addAll(issues.map((issue) => issue.causes == null ? issue : issue.withoutCauses()));
      }
    }
    return Fail(
      Issues.of(
        Issue(
          NoVariantMatched(discriminator: discriminator),
          causes: Issues.tryOf(causes),
        ),
      ),
    );
  }

  @override
  SchemaDescription describe() => .new(
    'union',
    constraints: withoutNulls({
      'discriminator': discriminator,
      'acceptsUnknown': unknown != null,
      'keepsFailures': onVariantFailure != null,
      'tryEach': fallback == .tryEach,
    }),
    children: {for (final MapEntry(:key, :value) in variants.entries) key: value.describe()},
    description: description,
  );
}

/// The key of the zone value that keeps the results of `UnionFallback.tryEach` in one parse.
const _tried = #cadence.union.tried;
