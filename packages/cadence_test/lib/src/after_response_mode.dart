/// The modes of the after-response work of `MkApp`.
library;

/// When `MkApp.send` runs the after-response work of a request, for example the `afterCommit` effects.
enum AfterResponseMode {
  /// `send` runs the work before it returns. A test can check the work at once. This is the default.
  beforeSendReturns,

  /// `send` returns the response first, and keeps the work. The work runs when the test calls `MkApp.settle`.
  ///
  /// Use this mode to test the state between the response and the work, as a client sees it.
  deferred,
}
