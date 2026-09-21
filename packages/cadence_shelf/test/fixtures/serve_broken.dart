import 'package:cadence_shelf/cadence_shelf.dart';

import 'hello_app.dart';

Future<void> main() => serveShelf(() => buildHello(broken: true), port: 0);
