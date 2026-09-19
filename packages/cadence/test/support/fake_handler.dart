import 'package:cadence/cadence.dart';

/// An action handler that answers `204` with no body. Its [name] tells which factory made it.
final class FakeHandler<I> extends ActionHandler<I> {
  /// Makes the handler with the [name].
  const FakeHandler([this.name = 'handler']);

  /// The name that the factory gave.
  final String name;

  @override
  Future<Reply> handle(I incoming, RequestContext ctx) async => const Reply.noContent();

  @override
  String toString() => 'FakeHandler($name)';
}
