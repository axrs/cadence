# The messages of the problems

Change the text of the messages that a client reads in a problem, and add languages, with the translation files of
[Slang](https://pub.dev/packages/slang). This page describes cadence 0.1, a pre-release.

## When to use it

| Task | Use |
|---|---|
| Change the English text of a message | Change its entry in `cadence_en.i18n.json` |
| Add a language | Add a file such as `cadence_de.i18n.json` |
| Find the messages that a language does not translate | `cadence messages check` |
| Change one message in Dart, with no files | A subclass of `EnglishIssueMessages`. See [Negotiation](../concepts/negotiation.md#languages) |

The text of a message is for a person. A client reads the `code`, the `pointer` and the `params` of an issue, and
these do not change with the language.

## Setup

1. Add `cadence_slang` and `slang` to the dependencies of the service.
2. Write the English file. The command writes an entry for each message of cadence, and the title of the status of
   each domain kind of the app:

   ```sh
   cadence messages init
   ```

3. Tell Slang how to read the file, in `slang.yaml`:

   ```yaml
   base_locale: en
   fallback_strategy: base_locale
   input_directory: lib/i18n
   output_directory: lib/i18n
   output_file_name: strings.g.dart
   namespaces: true
   string_interpolation: braces
   flutter_integration: false
   ```

   The name of the file, `cadence_en`, gives the namespace `cadence`. The placeholders use braces, for example
   `{limit}`. A server has no Flutter.

4. Run `dart run slang` each time that a file changes.

## The files

Each key is one text. An entry with a count gives a text for each plural form, and the count is `{n}`:

```json
{
  "notFound": "There is no {resource} with this id",
  "payloadTooLarge": {
    "one": "Must be at most {n} byte",
    "other": "Must be at most {n} bytes"
  },
  "title404": "The resource was not found",
  "shop": {
    "sku_taken": "The SKU {sku} is taken"
  }
}
```

- The key of a message of cadence comes from `MessageKey.of`, for example `tooSmallLengthAtLeast`. The key of a title
  is `title` and the status, for example `title404`.
- A domain kind uses its code: `shop.sku_taken` is the entry `sku_taken` in the map `shop`. Its params are the
  placeholders.
- An entry can leave out a placeholder. An entry with a placeholder that the message does not have is not used.

A file for another language gives only the keys that it translates:

```json
{
  "notFound": "Die {resource} gibt es nicht",
  "title404": "Die Ressource wurde nicht gefunden"
}
```

## The app

Load the locales, and give them to `App.build`:

<!-- sample: lib/guides/messages.dart#app -->
```dart
/// Builds the app of the notes with the messages of the translation files: English, and German for
/// `Accept-Language: de`. A message that the German file does not give falls back to the English file.
///
/// `slangLanguages` loads each locale, so it gives a `Future`. Call it before `App.build`.
Future<Checked<SimpleApp<NotesDeps>>> buildTranslatedNotesApp(NotesDeps root) async {
  final languages = await slangLanguages(AppLocale.values, base: AppLocale.en);
  return App.build(
    routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
    root: root,
    work: const UnitOfWork.none(reason: 'the notes are in memory'),
    languages: languages,
  );
}
```

The engine chooses the language from `Accept-Language`. A message that the German file does not give uses the
English file, and a key that no file gives uses the text of cadence.

## Find the messages that fall back

`cadence messages check` reads the files and the app. It lists, for each locale, the keys that fall back to the base
locale, and the keys that the base file does not give:

```text
en: each of the 120 messages has an entry.
de: 118 message(s) fall back to en:
  - authenticationInvalid
  - ...
```

It gives 1 if a message falls back, so CI can fail. Give `--base en-US` to compare each locale with `en-US`, and
`--dir` for another folder. It also lists the keys that no message uses, for example a key of a kind that you
removed.

## Limits

- The text of a message must not contain secrets or personal data. A client sees it.
- The file gives a text, not a code: a client must not read the message.
- `slangLanguages` loads each locale at the start, so all languages are in memory.
- The app function is then `async`. `cadence dev`, `cadence check` and the other commands await it. In a test, write
  `expectPass(await buildTranslatedNotesApp(root))`.

