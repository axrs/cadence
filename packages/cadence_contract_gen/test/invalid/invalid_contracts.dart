// Annotated classes with problems. The generator must report each problem. This file is not a fixture of
// build_runner, so no part file is written for it.
import 'package:cadence_contract/cadence_contract.dart';

/// Each field has a problem.
@OutgoingContract(name: 'OutgoingBroken')
final class OutgoingBroken {
  /// Makes the value.
  const OutgoingBroken({required this.noRule, required this.wrongRule, required this.when, required this.present});

  /// A field whose type has no rule.
  final Object noRule;

  /// A field whose rule gives a text.
  @Rule(TextRule())
  final int wrongRule;

  /// A type with a rule, but with no Data.
  @Rule(_DurationRule())
  final Duration when;

  /// `@Present()` on an outgoing field.
  @Present()
  @Rule(TextRule())
  final String? present;
}

/// A request with problems.
@IncomingRequest(name: 'IncomingBroken')
final class IncomingBroken {
  /// Makes the request.
  const IncomingBroken({required this.noSource, required this.page, required this.body});

  /// A field with no part of the request.
  @Rule(TextRule())
  final String noSource;

  /// A query field that is not nullable and has no default.
  @Query('page')
  @Rule(Integer())
  final int page;

  /// A body, but the contract has `BodyRule.none`.
  @Body()
  @Rule(TextRule())
  final String body;
}

/// Each field has a `Set` inside another type. The generator makes only a field of the type `Set`.
@IncomingBody(name: 'IncomingNestedSets')
final class IncomingNestedSets {
  /// Makes the body.
  const IncomingNestedSets({required this.groups, required this.byName, this.tags = const Patch.absent()});

  /// A list of sets.
  final List<Set<String>> groups;

  /// A map of sets.
  final Map<String, Set<String>> byName;

  /// A patch of a set.
  final Patch<Set<String>> tags;
}

/// A rule for a `Duration`. The generator cannot make the Data of a `Duration`.
final class _DurationRule extends Schema<Duration> {
  const _DurationRule();

  @override
  Checked<Duration> check(ParseContext context, Object? data) => const Pass(Duration.zero);

  @override
  SchemaDescription describe() => const TextRule().describe();
}
