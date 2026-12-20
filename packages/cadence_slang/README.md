# cadence_slang

The messages of the problems of cadence from the translations of [Slang](https://pub.dev/packages/slang). An app
changes the English text of each message, and adds languages, with translation files and no Dart code for each kind.

## What it does

- **`SlangIssueMessages`.** Gives the message of each issue and the title of each problem from the translations of
  one locale. The key of a text comes from `MessageKey`. An entry can use some of its arguments, or none.
- **`slangLanguages`.** Makes the `Languages` of an app from the locales of Slang. Each locale falls back to the base
  locale, then to the English messages of cadence.

## Install

Add the package to the dependencies of the service:

```yaml
dependencies:
  cadence_slang: ^1.0.0
```

The package is not on pub.dev yet. Until then, `pubspec_overrides.yaml` gives the path of a checkout: see
[Add a package of cadence](../../documentation/getting-started/installation.md#add-a-package-of-cadence). After that,
`dart pub add cadence_slang` adds it.

## Use

1. Run `cadence messages init`. It writes `lib/i18n/cadence_en.i18n.json` with the English text of each key, and an
   entry for each domain kind of the app.
2. Change the text. Add a file for each other locale, for example `cadence_de.i18n.json`.
3. Give Slang `namespaces: true`, `string_interpolation: braces` and `flutter_integration: false` in `slang.yaml`,
   then run `dart run slang`.
4. Give the result of `await slangLanguages(AppLocale.values, base: AppLocale.en)` to `App.build(languages:)`.

See [The messages of the problems](../../documentation/guides/messages.md) for the full guide.

## Its place in the packages

- It depends on `cadence`, `cadence_contract` and `slang`. It is the only package of cadence that imports `slang`.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).
