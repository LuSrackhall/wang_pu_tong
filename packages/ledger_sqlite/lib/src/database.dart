import 'dart:ffi';
import 'dart:io';

import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

/// Opens a ledger database.
///
/// On HarmonyOS NEXT the application must ship `libsqlite3.so` inside the HAP
/// (see docs/spikes/phase0-flutter-oh.md). Passing [dynamicLibraryPath]
/// overrides the library used on every platform, which also makes it possible
/// to point the spike at a specific SQLite build while evaluating Flutter-OH.
Database openLedgerDatabase(String path, {String? dynamicLibraryPath}) {
  if (dynamicLibraryPath != null) {
    open.overrideForAll(() => DynamicLibrary.open(dynamicLibraryPath));
  } else if (Platform.operatingSystem == 'ohos') {
    open.overrideForAll(() => DynamicLibrary.open('libsqlite3.so'));
  }
  return sqlite3.open(path);
}

/// In-memory database used by tests and benchmark harnesses.
Database openInMemoryLedgerDatabase() => sqlite3.openInMemory();
