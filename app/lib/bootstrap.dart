// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

import 'data/shell_repositories.dart';
import 'data/sqlite_storage.dart';
import 'shell/workspace_controller.dart';
import 'shell/workspace_models.dart';

/// Explicit composition root wiring persistence adapters, evaluator port,
/// and the single desktop [WorkspaceController].
final class AppDependencies {
  AppDependencies._({
    required this.storage,
    required this.accountSummaries,
    required this.preferences,
    required this.draftPersistence,
    required this.evaluator,
    required this.workspaceController,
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
    final draftPersistence = SqliteWorkspaceDraftRepository(storage);
    const evaluator = EmptyWorkspaceEvaluator();
    final workspaceController = WorkspaceController(
      accountSummaries: accountSummaries,
      preferences: preferences,
      draftPersistence: draftPersistence,
      evaluator: evaluator,
      startupError: startupError,
    );
    return AppDependencies._(
      storage: storage,
      accountSummaries: accountSummaries,
      preferences: preferences,
      draftPersistence: draftPersistence,
      evaluator: evaluator,
      workspaceController: workspaceController,
      databasePath: databasePath,
    );
  }

  /// Creates isolated in-memory dependencies for widget and unit tests.
  factory AppDependencies.forTest({
    StoragePort? storage,
    AccountSummaryPort? accountSummaries,
    AppPreferencesPort? preferences,
    WorkspaceDraftPersistencePort? draftPersistence,
    WorkspaceEvaluatorPort? evaluator,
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
    final resolvedDrafts =
        draftPersistence ?? SqliteWorkspaceDraftRepository(resolvedStorage);
    final resolvedEvaluator = evaluator ?? const EmptyWorkspaceEvaluator();

    final workspaceController = WorkspaceController(
      accountSummaries: resolvedAccounts,
      preferences: resolvedPreferences,
      draftPersistence: resolvedDrafts,
      evaluator: resolvedEvaluator,
      startupError: startupError,
    );

    return AppDependencies._(
      storage: resolvedStorage,
      accountSummaries: resolvedAccounts,
      preferences: resolvedPreferences,
      draftPersistence: resolvedDrafts,
      evaluator: resolvedEvaluator,
      workspaceController: workspaceController,
    );
  }

  final StoragePort storage;
  final AccountSummaryPort accountSummaries;
  final AppPreferencesPort preferences;
  final WorkspaceDraftPersistencePort draftPersistence;
  final WorkspaceEvaluatorPort evaluator;
  final WorkspaceController workspaceController;
  final String? databasePath;

  void dispose() {
    workspaceController.dispose();
    storage.close();
  }
}
