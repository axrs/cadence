// The lint test needs a `catch` with only `rethrow`.
// ignore_for_file: avoid-only-rethrow
// The fixtures of `avoid_throw_in_handler` and `avoid_null_assertion_in_handler`.
//
// A comment `expect_lint: <rule>` tells that the rule finds the next line.
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

final class GetNoteHandler extends ActionHandler<String> {
  const GetNoteHandler(this.notes);

  final Map<String, String?> notes;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    if (incoming.isEmpty) {
      // expect_lint: avoid_throw_in_handler
      throw ArgumentError.value(incoming);
    }
    // expect_lint: avoid_null_assertion_in_handler
    final title = notes[incoming]!;
    // expect_lint: avoid_null_assertion_in_handler
    final [first!, ...] = [notes[title]];
    final found = notes[first];
    if (found == null) return Reply.fail(const NotFound('note'));
    return Reply.fail(NotFound(found));
  }
}

final class NoteHandler extends ResourceHandler<String, int> {
  const NoteHandler();

  @override
  Future<Lookup<int>> load(String incoming, RequestContext ctx) async {
    try {
      return Lookup.found(int.parse(incoming));
    } on FormatException {
      // expect_lint: avoid_throw_in_handler
      rethrow;
    }
  }

  @override
  Future<Reply> handleFound(String incoming, int resource, RequestContext ctx) async {
    // expect_lint: avoid_throw_in_handler
    final names = [incoming].map<String>((name) => throw StateError(name));
    return Reply.fail(NotFound(names.join()));
  }
}

@noThrow
final class NotePolicy {
  const NotePolicy();

  int length(String? text) {
    // expect_lint: avoid_throw_in_handler
    if (text == null) throw const FormatException('empty');
    return text.length;
  }

  // expect_lint: avoid_null_assertion_in_handler
  int count(List<int>? items) => items!.length;

  Checked<int> parse(String text) => Pass(text.length);
}

// A class that is not a handler, and has no `@noThrow`. The rules do not examine it.
final class NoteHandlerHelper {
  int length(String? text) {
    if (text == null) throw const FormatException('empty');
    return text.length + <String?>[text][0]!.length;
  }
}

int topLevel(String? text) => text!.length;

void throwsAtTopLevel() => throw StateError('top level');
