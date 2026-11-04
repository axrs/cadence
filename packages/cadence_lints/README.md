# cadence_lints

The lint rules of cadence, as a plugin of the Dart analysis server. `dart analyze` and the IDE run them, and
`cadence check` runs them too. This package is part of cadence 0.1, a pre-release.

## What it does

- **No throwing.** A handler does not throw, and does not use `!`.
- **Checked stores.** A method of a store gives a `Future<Checked<T>>`.
- **Const rules.** Each rule is `const`.
- **Idempotency.** A `POST` or a `PATCH` endpoint declares its idempotency.
- **Generated contracts.** A quick fix changes a hand-written `RequestContract` into an annotated class.

## Install

The package is not on pub.dev yet. Until it is, give the plugin a path to a checkout of the cadence repository in
`analysis_options.yaml` (see [Installation](../../documentation/getting-started/installation.md)):

```yaml
plugins:
  cadence_lints:
    path: ../cadence/packages/cadence_lints
```

When the package is on pub.dev, give its version: `cadence_lints: ^0.1.0`. Restart the analysis server after you
change the plugins. The plugins need Dart 3.10 or later.

## The rules

| Rule | Finds |
|---|---|
| `avoid_throw_in_handler` | a `throw` or a `rethrow` in a handler (`ActionHandler`, `ResourceHandler`), in a function that answers a request (it takes a `RequestContext` and gives a `Future<Reply>`, for example for `Route.handle`), or in a class with `@noThrow` |
| `avoid_null_assertion_in_handler` | a `!` in an expression or a pattern, in a handler, in a function that answers a request, or in a class with `@noThrow` |
| `prefer_checked_store` | a public method of a class `…Store` that gives a `Future<T>`, not a `Future<Checked<T>>` |
| `rules_must_be_const` | a rule (a `Schema`) that is not `const`: a constructor, a class with no constructor, or a top-level or static variable. An annotation such as `@Rule(…)` accepts only a constant |
| `unsafe_methods_declare_idempotency` | a `POST` or a `PATCH` `Endpoint` with no `idempotency`, or with `Idempotency.none`. `App.build` fails for it |
| `prefer_generated_contracts` | a hand-written `Contract`, `RequestContract`, or `ObjectRule` that is not in a contract. The quick fix converts a `RequestContract` into an annotated class |

Each rule is on when the plugin is on. `rules_must_be_const` and `unsafe_methods_declare_idempotency` are errors,
`prefer_generated_contracts` is info, and the other rules are warnings. `cadence check` runs each rule except
`prefer_generated_contracts`.

[example/README.md](example/README.md) has one more example.

## Configuration

Each rule is on when the plugin is on. `rules_must_be_const` and `unsafe_methods_declare_idempotency` are errors,
`prefer_generated_contracts` is info, and the other rules are warnings. `cadence check` runs each rule except
`prefer_generated_contracts`.

To turn a rule off, give its name in `diagnostics`:

```yaml
plugins:
  cadence_lints:
    version: ^0.1.0
    diagnostics:
      prefer_checked_store: false
```

Restart the analysis server after you change the plugins. The plugins need Dart 3.10 or later.

## Its place in the packages

- It depends on `analysis_server_plugin`, `analyzer`, `analyzer_plugin`, `cadence`, `cadence_contract`,
  `cadence_contract_gen` and `dart_style`.
- A service does not import it. The analysis server loads it from `analysis_options.yaml`.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [The lints reference](../../documentation/reference/lints.md)
- [Handlers](../../documentation/concepts/handlers.md)
