import 'package:cadence_relic/cadence_relic.dart';

import 'hello_app.dart';

Future<void> main() => serveRelic(() => buildHello(broken: true), port: 0);
