// The samples of the example of `cadence_lints`. The plugin of the lints is not on in this package, so the first
// handler compiles with no diagnostic here.
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

// #docregion assertion
final class GetMyNotesHandler extends ActionHandler<void> {
  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    final subject = ctx.identity!.subject; // avoid_null_assertion_in_handler
    ctx.note('subject', subject);
    return const Reply.noContent();
  }
}
// #enddocregion assertion

/// The handler of the example with a check in place of the `!`.
final class GetMyNotesCheckedHandler extends ActionHandler<void> {
  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    // #docregion check
    final subject = ctx.identity?.subject;
    if (subject == null) return Reply.fail(const AuthenticationRequired());
    // #enddocregion check
    ctx.note('subject', subject);
    return const Reply.noContent();
  }
}
