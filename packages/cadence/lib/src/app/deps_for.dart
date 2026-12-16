/// Gives the [deps] as a [D] for the function of the [setting], for example `idempotency.store`.
///
/// If the [deps] are not a [D], throws a `StateError` that names the [setting] and the two types. Only a
/// function of the engine calls this function, and the safety net of the engine catches the error. A bare cast gives
/// a `TypeError` that does not name the setting.
D depsFor<D>(Object? deps, String setting) {
  if (deps is D) return deps;
  throw StateError(
    'the function of `$setting` takes a `$D`, but the dependencies of the request are a '
    '`${deps.runtimeType}`. Give the setting a function of the type of the dependencies of the request',
  );
}
