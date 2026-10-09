# cadence_lints

The lint rules of cadence, as a plugin of the Dart analysis server. `dart analyze` and the IDE run them.

Status: **pre-release**. The rules of the no-throw policy:

| Rule | Finds |
|---|---|
| `avoid_throw_in_handler` | a `throw` or a `rethrow` in a handler (`ActionHandler`, `ResourceHandler`), or in a class with `@noThrow` |
| `avoid_null_assertion_in_handler` | a `!` in an expression or a pattern, in a handler or in a class with `@noThrow` |
| `prefer_checked_store` | a public method of a class `…Store` that gives a `Future<T>`, not a `Future<Checked<T>>` |

Each rule is a warning, and is on when the plugin is on. Add the plugin to `analysis_options.yaml`:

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
