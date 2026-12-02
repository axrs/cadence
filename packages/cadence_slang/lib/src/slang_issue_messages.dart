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
  ///
  /// For each part, the method tries the forms of the arguments that [_forms] gives. Each argument is used as it is,
  /// as a number, or as a date. Thus a typed placeholder such as `{limit: num}` or `{resetsAt: DateTime}` works, also
  /// next to a placeholder of text. If no form works, the method gives `null`, and the message uses the fallback. This
  /// method does not throw.
  // The type of the function comes from the entry, so it has no fixed parameter list.
  // ignore: prefer-explicit-function-type
  static String? _call(Function function, Map<String, Object> args) {
    final forms = _forms(args);
    for (final part in _parts(args.keys.toList())) {
      for (final values in forms) {
        try {
          final result = Function.apply(function, const [], {for (final name in part) Symbol(name): values[name]});
          if (result is String) return result;
        } on Object {
          // The function does not take this part of the arguments, or not with these types. Try the next form.
        }
      }
    }
    return null;
  }

  /// The largest number of forms of the arguments that [_forms] gives.
  static const _maxForms = 16;

  /// Gives the forms of the [args] to try, the arguments as they are first.
  ///
  /// A text that is a number can also be a `num`, and a text that is a date can also be a `DateTime`. Each argument
  /// changes on its own. If there are more than [_maxForms] forms, gives the arguments as they are and with each
  /// change.
  static List<Map<String, Object>> _forms(Map<String, Object> args) {
    final choices = _choicesOf(args);
    var forms = [<String, Object>{}];
    for (final MapEntry(:key, value: options) in choices.entries) {
      forms = [
        for (final form in forms)
          for (final option in options) {...form, key: option},
      ];
      if (forms.length > _maxForms) return [args, _lastChoices(choices)];
    }
    return forms;
  }

  /// Gives the options of each argument of the [args]: the argument as it is first, then each change of it.
  static Map<String, List<Object>> _choicesOf(Map<String, Object> args) => {
    for (final MapEntry(:key, :value) in args.entries)
      key: [
        value,
        if (value is String) ...[?num.tryParse(value), ?DateTime.tryParse(value)],
      ],
  };

  /// Gives the arguments with the last option of each of the [choices].
  static Map<String, Object> _lastChoices(Map<String, List<Object>> choices) => {
    for (final MapEntry(:key, value: options) in choices.entries)
      // Each list of options has the argument as it is, so it is not empty.
      // ignore: avoid-unsafe-collection-methods
      key: options.last,
  };

  /// The largest number of arguments for which [_parts] gives each subset. A larger key gives fewer parts.
  static const _allSubsetsUpTo = 4;

  /// Gives the parts of the [names] to try, the largest first.
  ///
  /// For four names or less, gives each subset. For more names, gives all the names, then each name alone, then no
  /// name. Thus the number of calls stays small for a `DomainIssue` with many params.
  static List<List<String>> _parts(List<String> names) {
    if (names.length > _allSubsetsUpTo) {
      return [
        names,
        for (final name in names) [name],
        const [],
      ];
    }
    return [
      for (var mask = (1 << names.length) - 1; mask >= 0; mask--)
        [
          for (var index = 0; index < names.length; index++)
            if (mask & (1 << index) != 0) names[index],
        ],
    ]..sort((a, b) => b.length.compareTo(a.length));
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
