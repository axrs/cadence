// GENERATED CODE. Do not change this file. Run build_runner to write it again.

part of 'mk_archive_store.dart';

/// A call to a [ArchiveStore].
sealed class ArchiveStoreCall {}

/// A call of [ArchiveStore.delete].
final class DeleteCall extends ArchiveStoreCall {
  /// Makes the call with the arguments of the method.
  DeleteCall(this.id);

  /// The argument `id`.
  final String id;

  @override
  String toString() => 'DeleteCall(id: $id)';
}

/// A [ArchiveStore] that gives the answers of its queues, and records each call.
final class MkArchiveStore implements ArchiveStore {
  /// The answers and the calls of the methods that give `Checked<void>`: `delete`.
  final mk = MkQueue<ArchiveStoreCall, Checked<void>>(name: 'ArchiveStore');

  /// The number of answers of all queues that no call used.
  int get unused => mk.unused;

  /// The report of all queues: each answer and each call.
  String describe() => [mk.describe()].join('\n');

  @override
  Future<Checked<void>> delete(String id) => mk.reply(DeleteCall(id));
}

/// A [ArchiveStore] that gives each call to the function [answer], and records nothing.
final class FakeArchiveStore implements ArchiveStore {
  /// Makes the fake. The [answer] function gives the answer of each call. The answer must have the
  /// type that the method gives in its `Future`.
  FakeArchiveStore.handler(this.answer);

  /// Gives the answer of each call.
  final Future<Object?> Function(ArchiveStoreCall call) answer;

  @override
  Future<Checked<void>> delete(String id) async => (await answer(DeleteCall(id))) as Checked<void>;
}
