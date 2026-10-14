/// The error that the runtime reports to the Runtime API.
library;

/// The body of `POST /runtime/init/error` and of `POST /runtime/invocation/{id}/error`.
final class LambdaError {
  /// Makes the error of the [type] with the [message].
  const LambdaError(this.type, this.message, {this.stackTrace = const []});

  /// The type of the error, for example `Runtime.InitError`. The client also sends it in the header
  /// `Lambda-Runtime-Function-Error-Type`.
  final String type;

  /// The message for people.
  final String message;

  /// The lines of the stack trace, or an empty list.
  final List<String> stackTrace;

  /// The error as the JSON object of the Runtime API.
  Map<String, Object?> toJson() => {'errorType': type, 'errorMessage': message, 'stackTrace': stackTrace};

  @override
  String toString() => 'LambdaError($type: $message)';
}
