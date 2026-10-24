# Example

The rule `avoid_null_assertion_in_handler` finds the `!` in this handler:

```dart
final class GetMyNotesHandler extends ActionHandler<void> {
  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    final subject = ctx.identity!.subject; // avoid_null_assertion_in_handler
    …
  }
}
```

Read the value with a check instead, and give a reply for each case:

```dart
final subject = ctx.identity?.subject;
if (subject == null) return Reply.fail(const AuthenticationRequired());
```

The [lints reference](../../../documentation/reference/lints.md) describes each rule.
