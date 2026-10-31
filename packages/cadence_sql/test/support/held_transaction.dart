import 'package:cadence/cadence.dart';
import 'package:cadence_sql/cadence_sql.dart';

/// Gives a transaction of the [pool] that holds a connection, after it ran one statement.
///
/// The acquire timeout of the pool also includes the time to open a new connection. On a busy machine, the first
/// connection can take more time than a short timeout. Then the function tries again: the pool keeps the opened
/// connection, and gives it to the next transaction at once.
Future<PgTx> heldTransaction(PgPool pool) async {
  for (var attempt = 1; ; attempt++) {
    final transaction = (await pool.begin(const WorkOptions())).valueOrNull!;
    if ((await transaction.execute('SELECT 1')).isPass) return transaction;
    await transaction.rollback();
    if (attempt == 50) throw StateError('The pool gave no connection after $attempt attempts.');
  }
}
