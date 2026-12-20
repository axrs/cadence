// GENERATED CODE. Do not change this file. Run build_runner to write it again.

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_treble/cadence_treble.dart';

import 'notes_contracts.dart';

/// The typed result of `fetchNote`: one class for each documented status.
sealed class FetchNoteResponse {
  const FetchNoteResponse({required this.meta});

  /// The metadata of the response.
  final ResponseMeta meta;
}

/// The status 200 of `fetchNote`.
final class FetchNote200 extends FetchNoteResponse {
  /// Makes the result of the status 200.
  const FetchNote200(this.body, {required this.etag, required super.meta});

  /// The body of the response.
  final Note body;

  /// The value of the `etag` header.
  final String etag;
}

/// A status of 400 or more of `fetchNote`, with the issues of the problem.
final class FetchNoteProblem extends FetchNoteResponse {
  /// Makes the result from the [problem] response.
  FetchNoteProblem(this.problem) : super(meta: problem.meta);

  /// The problem response.
  final ProblemResponse problem;

  /// Each issue of the problem, as a class for its kind.
  List<FetchNoteIssue> get issues => [for (final issue in problem.issues) FetchNoteIssue.of(issue)];
}

/// An issue of a problem of `fetchNote`: one class for each kind that the endpoint declares.
sealed class FetchNoteIssue {
  const FetchNoteIssue(this.issue);

  /// Gives the class for the kind of the [issue].
  factory FetchNoteIssue.of(Issue issue) => switch (issue.kind) {
    final NotFound kind => FetchNoteNotFound(kind, issue),
    _ => FetchNoteOtherIssue(issue),
  };

  /// The issue, with its pointer and its severity.
  final Issue issue;
}

/// The issue `cadence.not_found`.
final class FetchNoteNotFound extends FetchNoteIssue {
  /// Makes the class for the [kind] of the [issue].
  const FetchNoteNotFound(this.kind, super.issue);

  /// The kind, with its typed values.
  final NotFound kind;
}

/// An issue with a different kind, for example an incorrect field or a code that the client does not know.
final class FetchNoteOtherIssue extends FetchNoteIssue {
  /// Makes the class for the [issue].
  const FetchNoteOtherIssue(super.issue);
}

/// The typed call of `fetchNote`. Each documented status gives a value of [FetchNoteResponse].
final TypedEndpoint<IncomingFetchNote, FetchNoteResponse> fetchNoteTyped = fetchNote.typed<FetchNoteResponse>(
  on: {
    200: (body, meta) {
      final etag = meta.etag;
      if (etag == null) return null;
      return FetchNote200(body as Note, etag: etag, meta: meta);
    },
  },
  problem: FetchNoteProblem.new,
);

/// The typed result of `createNote`: one class for each documented status.
sealed class CreateNoteResponse {
  const CreateNoteResponse({required this.meta});

  /// The metadata of the response.
  final ResponseMeta meta;
}

/// The status 201 of `createNote`.
final class NoteCreated extends CreateNoteResponse {
  /// Makes the result of the status 201.
  const NoteCreated(this.body, {required this.location, required super.meta});

  /// The body of the response.
  final Note body;

  /// The value of the `location` header.
  final Uri location;
}

/// A status of 400 or more of `createNote`, with the issues of the problem.
final class CreateNoteProblem extends CreateNoteResponse {
  /// Makes the result from the [problem] response.
  CreateNoteProblem(this.problem) : super(meta: problem.meta);

  /// The problem response.
  final ProblemResponse problem;

  /// Each issue of the problem, as a class for its kind.
  List<CreateNoteIssue> get issues => [for (final issue in problem.issues) CreateNoteIssue.of(issue)];
}

/// An issue of a problem of `createNote`: one class for each kind that the endpoint declares.
sealed class CreateNoteIssue {
  const CreateNoteIssue(this.issue);

  /// Gives the class for the kind of the [issue].
  factory CreateNoteIssue.of(Issue issue) => switch (issue.kind) {
    final TextTaken kind => CreateNoteTextTaken(kind, issue),
    final NotebookFull kind => CreateNoteNotebookFull(kind, issue),
    _ => CreateNoteOtherIssue(issue),
  };

  /// The issue, with its pointer and its severity.
  final Issue issue;
}

/// The issue `notes.text_taken`.
final class CreateNoteTextTaken extends CreateNoteIssue {
  /// Makes the class for the [kind] of the [issue].
  const CreateNoteTextTaken(this.kind, super.issue);

  /// The kind, with its typed values.
  final TextTaken kind;
}

/// The issue `notes.notebook_full`.
final class CreateNoteNotebookFull extends CreateNoteIssue {
  /// Makes the class for the [kind] of the [issue].
  const CreateNoteNotebookFull(this.kind, super.issue);

  /// The kind, with its typed values.
  final NotebookFull kind;
}

/// An issue with a different kind, for example an incorrect field or a code that the client does not know.
final class CreateNoteOtherIssue extends CreateNoteIssue {
  /// Makes the class for the [issue].
  const CreateNoteOtherIssue(super.issue);
}

/// The typed call of `createNote`. Each documented status gives a value of [CreateNoteResponse].
final TypedEndpoint<IncomingCreateNote, CreateNoteResponse> createNoteTyped = createNote.typed<CreateNoteResponse>(
  on: {
    201: (body, meta) {
      final location = meta.location;
      if (location == null) return null;
      return NoteCreated(body as Note, location: location, meta: meta);
    },
  },
  problem: CreateNoteProblem.new,
);
