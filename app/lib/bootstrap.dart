// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sheba_account/sheba_account.dart';
import 'package:sheba_adapter_chaldea_data/sheba_adapter_chaldea_data.dart';
import 'package:sheba_adapter_fgocapture/sheba_adapter_fgocapture.dart';
import 'package:sheba_battle/sheba_battle.dart';
import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sheba_game_data/sheba_game_data.dart';
import 'package:sheba_optimizer/sheba_optimizer.dart';

import 'data/shell_repositories.dart';
import 'data/sqlite_storage.dart';
import 'features/planner/optimizer_workspace_evaluator.dart';
import 'shell/workspace_controller.dart';
import 'shell/workspace_models.dart';

/// Explicit composition root wiring three-layer storage (`gamedata/` catalog,
/// `userdata/` snapshots & plans, and `cache/` lazy images), evaluator ports,
/// and the single desktop [WorkspaceController].
final class AppDependencies {
  AppDependencies._({
    required this.storage,
    required this.accountSummaries,
    required this.accountStore,
    required this.preferences,
    required this.draftPersistence,
    required this.evaluator,
    required this.catalogStore,
    required this.catalogParser,
    required this.catalogTransport,
    required this.imageCache,
    required this.captureRunner,
    required this.captureLocator,
    required this.workspaceController,
    this.databasePath,
    this.ownedTempDirectory,
  });

  /// Creates production portable dependencies rooted under [portableRoot]:
  /// - `<portableRoot>/userdata/sheba.db` (account snapshots & personal plans)
  /// - `<portableRoot>/gamedata/catalog.db` + `blobs/` (versioned read-only catalog)
  /// - `<portableRoot>/cache/images/` (lazy external artwork cache)
  factory AppDependencies.createPortable({
    required String databasePath,
    String? gameDataDirectory,
    String? cacheDirectory,
    CatalogTransportPort? catalogTransport,
    FgoCaptureRunnerPort? captureRunner,
    FgoCaptureOutputLocator? captureLocator,
    BattleEnginePort? battleEngine,
  }) {
    final portableRoot = Directory(databasePath).parent.parent.path;
    final resolvedGameDataDir =
        gameDataDirectory ?? p.join(portableRoot, 'gamedata');
    final resolvedCacheDir = cacheDirectory ?? p.join(portableRoot, 'cache');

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

    final catalogStore = GameDataCatalogStore(
      rootDirectory: resolvedGameDataDir,
    );
    final imageCache = LazyImageCache(cacheRoot: resolvedCacheDir);
    if (startupError == null) {
      try {
        catalogStore.open();
        imageCache.open();
      } catch (error) {
        startupError = error is ShebaError
            ? error
            : ShebaError(
                kind: ShebaFailureKind.storageFailure,
                summary: '无法初始化本地游戏资料缓存目录',
                nextAction: '请选择可写目录后重试',
                diagnosticDetail: 'catalog_open_failed: ${error.runtimeType}',
                causeCode: 'catalog_open_failed',
              );
      }
    }

    final accountSummaries = SqliteAccountSummaryRepository(storage);
    final accountStore = AccountStore(storage);
    final preferences = SqliteAppPreferencesRepository(storage);
    final draftPersistence = SqliteWorkspaceDraftRepository(storage);
    final evaluator = OptimizerWorkspaceEvaluator();
    const parser = ChaldeaCatalogParser();
    final transport = catalogTransport ?? HttpCatalogTransport();
    final resolvedCaptureRunner = captureRunner ?? ProcessFgoCaptureRunner();
    final resolvedCaptureLocator = captureLocator ?? FgoCaptureOutputLocator();
    final captureTasksRootDir = p.join(resolvedCacheDir, 'sync_tasks');

    final workspaceController = WorkspaceController(
      accountSummaries: accountSummaries,
      accountStore: accountStore,
      preferences: preferences,
      catalogRegionPreferences: preferences,
      capturePreferences: preferences,
      draftPersistence: draftPersistence,
      evaluator: evaluator,
      catalogStore: catalogStore,
      catalogParser: parser,
      catalogTransport: transport,
      imageCache: imageCache,
      captureRunner: resolvedCaptureRunner,
      captureLocator: resolvedCaptureLocator,
      captureTasksRootDir: captureTasksRootDir,
      battleEngine: battleEngine,
      storage: storage,
      databasePath: databasePath,
      storageMigrations: shebaShellMigrations,
      startupError: startupError,
    );
    return AppDependencies._(
      storage: storage,
      accountSummaries: accountSummaries,
      accountStore: accountStore,
      preferences: preferences,
      draftPersistence: draftPersistence,
      evaluator: evaluator,
      catalogStore: catalogStore,
      catalogParser: parser,
      catalogTransport: transport,
      imageCache: imageCache,
      captureRunner: resolvedCaptureRunner,
      captureLocator: resolvedCaptureLocator,
      workspaceController: workspaceController,
      databasePath: databasePath,
    );
  }

  /// Creates isolated in-memory / temp-dir dependencies for widget and unit
  /// tests (strictly offline by default).
  factory AppDependencies.forTest({
    StoragePort? storage,
    AccountSummaryPort? accountSummaries,
    AccountStore? accountStore,
    AppPreferencesPort? preferences,
    CatalogRegionPreferencePort? catalogRegionPreferences,
    CapturePreferencesPort? capturePreferences,
    WorkspaceDraftPersistencePort? draftPersistence,
    WorkspaceEvaluatorPort? evaluator,
    SolverWorkerPort? solverWorker,
    GameDataCatalogStore? catalogStore,
    CatalogParserPort? catalogParser,
    CatalogTransportPort? catalogTransport,
    LazyImageCache? imageCache,
    ImageFetchPort? imageFetcher,
    FgoCaptureRunnerPort? captureRunner,
    FgoCaptureOutputLocator? captureLocator,
    String? captureTasksRootDir,
    BattleEnginePort? battleEngine,
    String? databasePath,
    ShebaError? startupError,
  }) {
    final resolvedStorage = storage ??
        ShebaSqliteStorage.inMemory(migrations: shebaShellMigrations);
    if (startupError == null && !resolvedStorage.isOpen) {
      resolvedStorage.open();
    }

    Directory? ownedTemp;
    final GameDataCatalogStore resolvedCatalogStore;
    final LazyImageCache resolvedImageCache;
    if (imageCache != null) {
      resolvedImageCache = imageCache;
      if (startupError == null) {
        resolvedImageCache.open();
      }
      if (catalogStore != null) {
        resolvedCatalogStore = catalogStore;
        if (startupError == null && !resolvedCatalogStore.isOpen) {
          resolvedCatalogStore.open();
        }
      } else {
        ownedTemp = Directory.systemTemp.createTempSync('sheba_app_test_');
        resolvedCatalogStore = GameDataCatalogStore(
          rootDirectory: p.join(ownedTemp.path, 'gamedata'),
        );
        if (startupError == null) {
          resolvedCatalogStore.open();
        }
      }
    } else if (catalogStore != null) {
      resolvedCatalogStore = catalogStore;
      if (startupError == null && !resolvedCatalogStore.isOpen) {
        resolvedCatalogStore.open();
      }
      resolvedImageCache = LazyImageCache(
        cacheRoot: p.join(
          Directory(resolvedCatalogStore.rootDirectory).parent.path,
          'cache',
        ),
      );
      if (startupError == null) {
        resolvedImageCache.open();
      }
    } else {
      ownedTemp = Directory.systemTemp.createTempSync('sheba_app_test_');
      resolvedCatalogStore = GameDataCatalogStore(
        rootDirectory: p.join(ownedTemp.path, 'gamedata'),
      );
      resolvedImageCache = LazyImageCache(
        cacheRoot: p.join(ownedTemp.path, 'cache'),
      );
      if (startupError == null) {
        resolvedCatalogStore.open();
        resolvedImageCache.open();
      }
    }

    final resolvedAccounts =
        accountSummaries ?? SqliteAccountSummaryRepository(resolvedStorage);
    final resolvedAccountStore = accountStore ??
        (accountSummaries == null ? AccountStore(resolvedStorage) : null);
    final defaultPrefs = SqliteAppPreferencesRepository(resolvedStorage);
    final resolvedPreferences = preferences ?? defaultPrefs;
    final resolvedRegionPrefs = catalogRegionPreferences ?? defaultPrefs;
    final resolvedCapturePrefs = capturePreferences ?? defaultPrefs;
    final resolvedDrafts =
        draftPersistence ?? SqliteWorkspaceDraftRepository(resolvedStorage);
    final resolvedEvaluator =
        evaluator ?? OptimizerWorkspaceEvaluator(worker: solverWorker);
    final resolvedParser = catalogParser ?? const ChaldeaCatalogParser();
    final resolvedTransport =
        catalogTransport ?? const OfflineCatalogTransport();
    final resolvedCaptureRunner = captureRunner ?? ProcessFgoCaptureRunner();
    final resolvedCaptureLocator = captureLocator ??
        FgoCaptureOutputLocator(
          pollInterval: const Duration(milliseconds: 10),
        );
    final resolvedCaptureTasksDir = captureTasksRootDir ??
        p.join(resolvedImageCache.cacheRoot, 'sync_tasks');

    final workspaceController = WorkspaceController(
      accountSummaries: resolvedAccounts,
      accountStore: resolvedAccountStore,
      preferences: resolvedPreferences,
      catalogRegionPreferences: resolvedRegionPrefs,
      capturePreferences: resolvedCapturePrefs,
      draftPersistence: resolvedDrafts,
      evaluator: resolvedEvaluator,
      catalogStore: resolvedCatalogStore,
      catalogParser: resolvedParser,
      catalogTransport: resolvedTransport,
      imageCache: resolvedImageCache,
      imageFetcher: imageFetcher ?? const OfflineImageFetchPort(),
      captureRunner: resolvedCaptureRunner,
      captureLocator: resolvedCaptureLocator,
      captureTasksRootDir: resolvedCaptureTasksDir,
      battleEngine: battleEngine,
      storage: resolvedStorage,
      databasePath: databasePath,
      storageMigrations: shebaShellMigrations,
      startupError: startupError,
    );

    return AppDependencies._(
      storage: resolvedStorage,
      accountSummaries: resolvedAccounts,
      accountStore: resolvedAccountStore,
      preferences: resolvedPreferences,
      draftPersistence: resolvedDrafts,
      evaluator: resolvedEvaluator,
      catalogStore: resolvedCatalogStore,
      catalogParser: resolvedParser,
      catalogTransport: resolvedTransport,
      imageCache: resolvedImageCache,
      captureRunner: resolvedCaptureRunner,
      captureLocator: resolvedCaptureLocator,
      workspaceController: workspaceController,
      ownedTempDirectory: ownedTemp,
    );
  }

  final StoragePort storage;
  final AccountSummaryPort accountSummaries;
  final AccountStore? accountStore;
  final AppPreferencesPort preferences;
  final WorkspaceDraftPersistencePort draftPersistence;
  final WorkspaceEvaluatorPort evaluator;
  final GameDataCatalogStore catalogStore;
  final CatalogParserPort catalogParser;
  final CatalogTransportPort catalogTransport;
  final LazyImageCache imageCache;
  final FgoCaptureRunnerPort captureRunner;
  final FgoCaptureOutputLocator captureLocator;
  final WorkspaceController workspaceController;
  final String? databasePath;
  final Directory? ownedTempDirectory;

  void dispose() {
    workspaceController.dispose();
    imageCache.close();
    catalogStore.close();
    storage.close();
    final temp = ownedTempDirectory;
    if (temp != null && temp.existsSync()) {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
}
