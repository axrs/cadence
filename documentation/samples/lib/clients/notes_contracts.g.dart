// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'notes_contracts.dart';

/// The description of the issue kind [TextTaken]: its code, its status and its `fromParams`.
const _$TextTakenInfo = IssueInfo<TextTaken>('notes.text_taken', status: 409, fromParams: _$TextTakenFromParams);

/// Makes a [TextTaken] from the params of a problem. If a param is missing or not correct, gives a `Fail`.
///
/// A param that the kind does not know is not an issue, because a later version of the server can add params.
Checked<TextTaken> _$TextTakenFromParams(Map<String, Object?> params) =>
    const ObjectRule(_$TextTakenRead, strict: false).parse(params);

Checked<TextTaken> _$TextTakenRead(ObjectReader f) {
  final text = f.required('text', const Described(TextRule(), 'The text that another note has.'));
  return f.build(() => TextTaken(text.value));
}

/// The members of the issue kind [TextTaken]: `descriptor` and `params`. Only [TextTaken] mixes in this mixin.
base mixin _$TextTakenIssue on DomainIssue {
  @override
  IssueInfo<TextTaken> get descriptor => _$TextTakenInfo;

  @override
  Map<String, Object?> get params {
    final value = this as TextTaken;
    return {
      'text': value.text,
    };
  }
}

/// The description of the issue kind [NotebookFull]: its code, its status and its `fromParams`.
const _$NotebookFullInfo = IssueInfo<NotebookFull>(
  'notes.notebook_full',
  status: 409,
  fromParams: _$NotebookFullFromParams,
);

/// Makes a [NotebookFull] from the params of a problem. If a param is missing or not correct, gives a `Fail`.
///
/// A param that the kind does not know is not an issue, because a later version of the server can add params.
Checked<NotebookFull> _$NotebookFullFromParams(Map<String, Object?> params) =>
    const ObjectRule(_$NotebookFullRead, strict: false).parse(params);

Checked<NotebookFull> _$NotebookFullRead(ObjectReader f) {
  final limit = f.required('limit', const Described(Integer(), 'The maximum number of notes.'));
  return f.build(() => NotebookFull(limit.value));
}

/// The members of the issue kind [NotebookFull]: `descriptor` and `params`. Only [NotebookFull] mixes in this mixin.
base mixin _$NotebookFullIssue on DomainIssue {
  @override
  IssueInfo<NotebookFull> get descriptor => _$NotebookFullInfo;

  @override
  Map<String, Object?> get params {
    final value = this as NotebookFull;
    return {
      'limit': value.limit,
    };
  }
}

/// The description of the issue kind [AppTooOld]: its code, its status and its `fromParams`.
const _$AppTooOldInfo = IssueInfo<AppTooOld>('notes.app_too_old', status: 400, fromParams: _$AppTooOldFromParams);

/// Makes a [AppTooOld] from the params of a problem. If a param is missing or not correct, gives a `Fail`.
///
/// A param that the kind does not know is not an issue, because a later version of the server can add params.
Checked<AppTooOld> _$AppTooOldFromParams(Map<String, Object?> params) =>
    const ObjectRule(_$AppTooOldRead, strict: false).parse(params);

Checked<AppTooOld> _$AppTooOldRead(ObjectReader f) {
  final minimum = f.required(
    'minimum',
    const Described(Integer(), 'The oldest version of the app that the server accepts.'),
  );
  return f.build(() => AppTooOld(minimum.value));
}

/// The members of the issue kind [AppTooOld]: `descriptor` and `params`. Only [AppTooOld] mixes in this mixin.
base mixin _$AppTooOldIssue on DomainIssue {
  @override
  IssueInfo<AppTooOld> get descriptor => _$AppTooOldInfo;

  @override
  Map<String, Object?> get params {
    final value = this as AppTooOld;
    return {
      'minimum': value.minimum,
    };
  }
}
