/// The messages of the problems from the translations of Slang.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:slang/slang.dart';

/// Gives the messages of the problems from the translations of one locale of Slang.
///
/// The translations must have the entries that `cadence messages init` writes, in the namespace [prefix]. The key of
/// an issue comes from `MessageKey.of`, and the key of a title comes from `MessageKey.title`. A key that has no text
/// in the translations uses [fallback].
///
/// An entry can use a part of the arguments of its key, or none. This class gives the entry the arguments that it
/// takes.
final class SlangIssueMessages implements IssueMessages {
  /// Makes the messages from the [lookup] of one locale: the flat map of Slang, which gives an entry by its path.
  ///
  /// The default [prefix] is `cadence.`: the namespace of the file `cadence_<locale>.i18n.json`. Give an empty
  /// prefix if the entries are at the root of the translations. The default [fallback] is the English messages.
  SlangIssueMessages(
    Object? Function(String path) lookup, {
    this.prefix = 'cadence.',
    this.fallback = const EnglishIssueMessages(),
  }) : _lookup = lookup;

  /// Makes the messages from the translations of the [locale], as `SlangIssueMessages.new` tells.
  ///
  /// This method loads the translations with `build`, so it works with the lazy loading of Slang.
  static Future<SlangIssueMessages> of<E extends BaseAppLocale<E, T>, T extends BaseTranslations<E, T>>(
    E locale, {
    String prefix = 'cadence.',
    IssueMessages fallback = const EnglishIssueMessages(),
  }) async => .new((await locale.build()).$meta.getTranslation, prefix: prefix, fallback: fallback);

  /// The text before each key, for example `cadence.`.
  final String prefix;

  /// The messages of a key that has no text in the translations.
  final IssueMessages fallback;

  final Object? Function(String path) _lookup;

  @override
  String message(Issue issue) => textOf(MessageKey.of(issue)) ?? fallback.message(issue);

  @override
  String title(int status) => textOf(MessageKey.title(status)) ?? fallback.title(status);

  /// Gives the text of the [key] in the translations, or `null` if the translations have no text for it.
  String? textOf(MessageKey key) {
    final Object? entry;
    try {
      entry = _lookup('$prefix${key.key}');
    } on Object {
      return null;
    }
    return switch (entry) {
      final String text => text,
      // Slang makes a function with named parameters for an entry with placeholders. Its type comes from the entry.
      // ignore: prefer-explicit-function-type
      final Function function => _call(function, key.args),
      _ => null,
    };
  }

  /// Calls the [function] of an entry with the largest part of [args] that it takes.
  // The type of the function comes from the entry, so it has no fixed parameter list.
  // ignore: prefer-explicit-function-type
  static String? _call(Function function, Map<String, Object> args) {
    final names = args.keys.toList();
    // Try each part of the arguments, the largest first. A key has three arguments or less.
    final parts = [
      for (var mask = (1 << names.length) - 1; mask >= 0; mask--)
        [
          for (var index = 0; index < names.length; index++)
            if (mask & (1 << index) != 0) names[index],
        ],
    ]..sort((a, b) => b.length.compareTo(a.length));
    for (final part in parts) {
      try {
        final result = Function.apply(function, const [], {for (final name in part) Symbol(name): args[name]});
        if (result is String) return result;
      } on NoSuchMethodError {
        // The function does not take this part of the arguments. Try the next part.
      }
    }
    return null;
  }
}

/// Makes the [Languages] of an app from the [locales] of Slang.
///
/// The [base] locale gives the default messages, and its language tag is the default language. Each other locale
/// falls back to the [base] locale, then to the English messages. The engine chooses a locale by its language tag,
/// for example `de` or `en-US`, from `Accept-Language`.
///
/// This function loads each locale with `build`, so it works with the lazy loading of Slang. Call it before
/// `App.build`, and give the result to `languages`.
Future<Languages> slangLanguages<E extends BaseAppLocale<E, T>, T extends BaseTranslations<E, T>>(
  Iterable<E> locales, {
  required E base,
  String prefix = 'cadence.',
}) async {
  final messages = await SlangIssueMessages.of<E, T>(base, prefix: prefix);
  return Languages(
    messages: messages,
    others: {
      for (final locale in locales)
        if (locale != base)
          locale.languageTag: await SlangIssueMessages.of<E, T>(locale, prefix: prefix, fallback: messages),
    },
    defaultLanguage: base.languageTag,
  );
}
