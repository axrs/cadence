# cadence_slang

The messages of the problems of cadence from the translations of [Slang](https://pub.dev/packages/slang). An app
changes the English text of each message, and adds languages, with translation files and no Dart code for each kind.
This package is part of cadence 0.1, a pre-release.

## What it does

- **`SlangIssueMessages`.** Gives the message of each issue and the title of each problem from the translations of
  one locale. The key of a text comes from `MessageKey`. An entry can use some of its arguments, or none.
- **`slangLanguages`.** Makes the `Languages` of an app from the locales of Slang. Each locale falls back to the base
  locale, then to the English messages of cadence.

## Install

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```yaml
dependencies:
  cadence_slang:
    path: ../cadence/packages/cadence_slang
```

## Use

1. Run `cadence messages init`. It writes `lib/i18n/cadence_en.i18n.json` with the English text of each key, and an
   entry for each domain kind of the app.
2. Change the text. Add a file for each other locale, for example `cadence_de.i18n.json`.
3. Give Slang `namespaces: true`, `string_interpolation: braces` and `flutter_integration: false` in `slang.yaml`,
   then run `dart run slang`.
4. Give the result of `await slangLanguages(AppLocale.values, base: AppLocale.en)` to `App.build(languages:)`.

## Its place in the packages

- It depends on `cadence`, `cadence_contract` and `slang`. It is the only package of cadence that imports `slang`.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).
