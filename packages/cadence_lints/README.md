# cadence_lints

The lint rules of cadence, as a plugin of the Dart analysis server. `dart analyze` and the IDE run them.

Status: **pre-release**. The rules:

| Rule | Finds |
|---|---|
| `avoid_throw_in_handler` | a `throw` or a `rethrow` in a handler (`ActionHandler`, `ResourceHandler`), or in a class with `@noThrow` |
| `avoid_null_assertion_in_handler` | a `!` in an expression or a pattern, in a handler or in a class with `@noThrow` |
| `prefer_checked_store` | a public method of a class `…Store` that gives a `Future<T>`, not a `Future<Checked<T>>` |
| `rules_must_be_const` | a rule (a `Schema`) that is not `const`: a constructor, a class with no constructor, or a top-level or static variable. An annotation such as `@Rule(…)` accepts only a constant |
| `unsafe_methods_declare_idempotency` | a `POST` or a `PATCH` `Endpoint` with no `idempotency`, or with `Idempotency.none`. `App.build` fails for it |
| `prefer_generated_contracts` | a hand-written `Contract`, `RequestContract`, or `ObjectRule` that is not in a contract. The quick fix converts a `RequestContract` into an annotated class |

Each rule is on when the plugin is on. `rules_must_be_const` and `unsafe_methods_declare_idempotency` are errors, `prefer_generated_contracts` is info, and the other rules are warnings. `cadence check` runs each rule except `prefer_generated_contracts`. Add the plugin to `analysis_options.yaml`:

```yaml
plugins:
  cadence_lints: ^0.1.0-dev
```

To turn a rule off, give its name in `diagnostics`:

```yaml
plugins:
  cadence_lints:
    version: ^0.1.0
    diagnostics:
      prefer_checked_store: false
```

Restart the analysis server after you change the plugins. The plugins need Dart 3.10 or later.
