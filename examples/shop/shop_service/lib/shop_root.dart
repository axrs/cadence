/// The root of the shop service.
library;

import 'memory_database.dart';

/// The things that live for the whole process: the database, and later the pools and the clients.
///
/// `localRoot` makes a root with a database in memory. A runtime with a database server makes its own root.
final class ShopRoot {
  /// Makes the root.
  const ShopRoot({required this.database});

  /// The database. Each request uses one transaction of it.
  final MemoryDatabase database;
}
