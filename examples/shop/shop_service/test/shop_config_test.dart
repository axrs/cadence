/// Tests the configuration of the shop: the defaults, and every bad variable at once.
library;

import 'package:cadence/cadence.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

void main() {
  test('an empty environment gives the defaults', () {
    final config = ShopConfig.fromEnvironment(const {}).valueOrNull!;
    expect(
      (config.port, config.adminPort, config.logFormat, config.commitDelay),
      (8080, 8081, LogFormat.jsonl, Duration.zero),
    );
    expect(
      (config.workers, config.minimumClientVersion, config.databaseUrl, config.databasePath),
      (null, null, null, null),
    );
  });

  test('the variables become typed values, and the database URL is a secret', () {
    final config = ShopConfig.fromEnvironment(const {
      'PORT': '9000',
      'SHOP_LOG_FORMAT': 'text',
      'SHOP_MINIMUM_CLIENT_VERSION': '3',
      'DATABASE_URL': 'postgres://shop:hunter2@localhost/shop',
      'SHOP_COMMIT_DELAY_MS': '2000',
    }).valueOrNull!;
    expect((config.port, config.logFormat, config.minimumClientVersion), (9000, LogFormat.text, 3));
    expect(config.commitDelay, const Duration(seconds: 2));
    expect(config.databaseUrl!.value, contains('hunter2'));
    expect('$config', isNot(contains('hunter2')));
  });

  test('PORT=80a does not start on 8080: each bad variable is an issue, all at once', () {
    final issues = ShopConfig.fromEnvironment(const {
      'PORT': '80a',
      'SHOP_ADMIN_PORT': '70000',
      'SHOP_LOG_FORMAT': 'xml',
      'DATABASE_URL': '',
    }).issuesOrNull!;
    expect(
      [for (final issue in issues) issue.pointer],
      [
        '/config/PORT',
        '/config/SHOP_ADMIN_PORT',
        '/config/SHOP_LOG_FORMAT',
        '/config/DATABASE_URL',
      ],
    );
  });
}
