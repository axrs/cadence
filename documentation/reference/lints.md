# Lint rules

Each rule of `cadence_lints`, with its severity and its fix. `tool/gen_reference.dart` writes this page from the code. Do not change it. This page describes cadence 0.1, a pre-release.

Each rule is on when the plugin is on. To turn a rule off, set it to `false` in the `diagnostics` of the plugin in `analysis_options.yaml`. See the [`cadence_lints` README](../../packages/cadence_lints/README.md).

| Rule | Severity | Message | Fix |
|---|---|---|---|
| [`avoid_null_assertion_in_handler`](#avoid_null_assertion_in_handler) | warning | Do not use ! on a nullable value in a handler, or in a class with @noThrow. The ! throws if the value is null. | Examine the value for null, and give a failure as a value. |
| [`avoid_throw_in_handler`](#avoid_throw_in_handler) | warning | Do not throw in a handler, or in a class with @noThrow. | Give the failure as a value: a Reject, a Reply.fail or a Checked. |
| [`prefer_checked_store`](#prefer_checked_store) | warning | The public method of a store gives a Future&lt;Checked&lt;T&gt;&gt;, not a Future&lt;T&gt;. | Change the type to Future&lt;Checked&lt;T&gt;&gt;. Use Checked.guardAsync for code that can throw. |
| [`prefer_generated_contracts`](#prefer_generated_contracts) | info | This contract is hand-written. The generator can write it from an annotated class. | Annotate the class, for example with @IncomingRequest, and run build_runner. |
| [`rules_must_be_const`](#rules_must_be_const) | error | A rule must be const, so that an annotation can use it. | Make the constructor const, or declare the variable with const. |
| [`unsafe_methods_declare_idempotency`](#unsafe_methods_declare_idempotency) | error | A POST or a PATCH endpoint must declare its idempotency. App.build fails for this endpoint. | Give Idempotency.required, Idempotency.optional, or Idempotency.notApplicable with a reason. |

## avoid_null_assertion_in_handler

The rule finds the `!` of an expression and the `!` of a pattern. If the value is `null`, the `!` throws.

## avoid_throw_in_handler

A handler gives a failure as a value: a `Reject`, a `Reply.fail` or a `Checked`. The safety net of the engine
changes an exception into a `500` response.

## prefer_checked_store

A store is a class whose name ends with `Store`. A store gives a failure as a `Fail`, so a handler cannot forget
it. The rule does not examine:

- a method with `@override`, because its type comes from the supertype,
- a static method, a getter, a setter or an operator,
- a method that does not give a `Future` or a `FutureOr`.

## prefer_generated_contracts

The generator of `cadence_contract_gen` writes the same contract from an annotated class. A hand-written
contract is also correct, so the severity is info. The rule does not examine a generated file (`.g.dart`) or a
package of cadence. The quick fix `ConvertToAnnotations` changes a `RequestContract` into an annotated class.

## rules_must_be_const

An annotation such as `@Rule(ProductRules.name)` accepts only a constant. A hand-written contract and a generated
contract can thus share a rule only if the rule is `const`. The rule finds:

- a generative constructor of a subclass of `Schema` that is not `const`,
- a subclass of `Schema` with no constructor, because the default constructor is not `const`,
- a top-level variable or a static field of a `Schema` type that is not `const`.

## unsafe_methods_declare_idempotency

`App.build` fails for such an endpoint when `IdempotencyPolicy.requireDeclaration` is on. This rule shows the
same problem in the IDE. The rule examines each `Endpoint` of `cadence_contract`:

- The method comes from `Endpoint.post` or `Endpoint.patch`, or from the `method` argument of `Endpoint`.
- If the `idempotency` argument is not there, the value is `Idempotency.none`.

The rule does not examine an argument that is not a constant.
