// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'data/shell_repositories.dart';
import 'data/sqlite_storage.dart';
import 'shell/shell_controller.dart';

/// Explicit composition root wiring persistence adapters and shell state.
final class AppDependencies {
  AppDependencies._({
    required this.storage,
    required this.accountSummaries,
    required this.preferences,
    required this.shellController,
    this.databasePath,
  });

  /// Creates production portable dependencies rooted at [databasePath].
  factory AppDependencies.createPortable({required String databasePath}) {
    final storage = ShebaSqliteStorage.file(
      databasePath: databasePath,
      migrations: shebaShellMigrations,
    );
    ShebaError? startupError;
    try {
      storage.open();
    } on ShebaError catch (error) {
      startupError = error;
    }

    final accountSummaries = SqliteAccountSummaryRepository(storage);
    final preferences = SqliteAppPreferencesRepository(storage);
    final shellController = ShellController(
      accountSummaries: accountSummaries,
      preferences: preferences,
      startupError: startupError,
    );
    return AppDependencies._(
      storage: storage,
      accountSummaries: accountSummaries,
      preferences: preferences,
      shellController: shellController,
      databasePath: databasePath,
    );
  }

  /// Creates isolated in-memory dependencies for widget and unit tests.
  factory AppDependencies.forTest({
    StoragePort? storage,
    AccountSummaryPort? accountSummaries,
    AppPreferencesPort? preferences,
    ShebaError? startupError,
  }) {
    final resolvedStorage = storage ??
        ShebaSqliteStorage.inMemory(migrations: shebaShellMigrations);
    if (startupError == null && !resolvedStorage.isOpen) {
      resolvedStorage.open();
    }

    final resolvedAccounts =
        accountSummaries ?? SqliteAccountSummaryRepository(resolvedStorage);
    final resolvedPreferences =
        preferences ?? SqliteAppPreferencesRepository(resolvedStorage);
    final shellController = ShellController(
      accountSummaries: resolvedAccounts,
      preferences: resolvedPreferences,
      startupError: startupError,
    );

    return AppDependencies._(
      storage: resolvedStorage,
      accountSummaries: resolvedAccounts,
      preferences: resolvedPreferences,
      shellController: shellController,
    );
  }

  final StoragePort storage;
  final AccountSummaryPort accountSummaries;
  final AppPreferencesPort preferences;
  final ShellController shellController;
  final String? databasePath;

  void dispose() {
    shellController.dispose();
    storage.close();
  }
}
