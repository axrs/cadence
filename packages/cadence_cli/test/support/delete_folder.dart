/// The deletion of a temporary folder of a test.
library;

import 'dart:io';

/// Deletes the [folder] and its files, and tries again for a short time if a file is in use.
///
/// On Windows, a process that a test stopped can keep a file open for a short time after it exits. Then a deletion
/// fails with the error 32. This function tries again each 200 ms, for a maximum of 10 seconds. If the folder is
/// still there after that, the function returns without an error: the folder is a temporary folder.
Future<void> deleteFolder(Directory folder) async {
  final until = DateTime.now().add(const Duration(seconds: 10));
  while (folder.existsSync()) {
    try {
      await folder.delete(recursive: true);
    } on FileSystemException {
      if (DateTime.now().isAfter(until)) return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }
}
