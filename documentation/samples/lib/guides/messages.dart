/// The samples of the guide about the messages of the problems.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_slang/cadence_slang.dart';

import '../concepts/architecture.dart';
import 'i18n/strings.g.dart';

// #docregion app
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
// #enddocregion app
