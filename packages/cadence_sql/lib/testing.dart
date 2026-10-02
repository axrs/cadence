/// The test helpers of `cadence_sql`: a throwaway Postgres database in a container.
///
/// Import this library only in tests and in local tools. It starts a container with `docker` or `podman`.
library;

export 'src/postgres_container.dart';
