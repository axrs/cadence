/// The id of an effect.
library;

/// The id of an effect, a ULID. It does not change across retries, so a handler can use it as an idempotency key.
///
/// The type is a view of the text, so each read of a `String` also works. An `EffectId` and the id of another kind
/// of record are different types, so a call cannot mix them.
extension type const EffectId(String value) implements String {}
