// A test starts this program. The file is not a test.
// ignore_for_file: prefer-correct-test-file-name
import 'package:cadence_shelf/cadence_shelf.dart';

import 'hello_app.dart';

Future<void> main() => serveShelf(() => buildHello(broken: true), port: 0);
