/// The roots that `cadence.yaml` names for the `cadence` command.
library;

import 'todo_database.dart';

/// Makes the root of the tooling commands, for example `cadence routes`: an empty database in memory.
///
/// The function does no I/O. The tooling commands build the app with it, and do not serve requests.
TodoDatabase toolingRoot() => TodoDatabase();

/// Makes the root of `cadence dev`: an empty database in memory.
///
/// The data is lost when `cadence dev` stops or starts again. A hot reload keeps the data.
TodoDatabase devRoot() => TodoDatabase();
