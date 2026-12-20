// SPDX-License-Identifier: AGPL-3.0-only

import 'identifiers.dart';

/// Ordered, transactional SQLite schema migration definition.
final class StorageMigration {
  StorageMigration({
    required this.version,
    required this.description,
    required List<String> statements,
  }) : statements = List<String>.unmodifiable(statements) {
    if (version <= 0) {
      throw RangeError.value(version, 'version', 'version must be > 0');
    }
    if (description.trim().isEmpty) {
      throw const FormatException('description must not be empty');
    }
    if (this.statements.isEmpty) {
      throw const FormatException('statements must not be empty');
    }
  }

  final int version;
  final String description;
  final List<String> statements;
}

typedef StorageRow = Map<String, Object?>;

/// Active database transaction handle passed to callers of [StoragePort].
abstract interface class StorageTransaction {
  void execute(String sql, [List<Object?> parameters = const []]);
  List<StorageRow> select(String sql, [List<Object?> parameters = const []]);
}

/// Platform-neutral persistence port backed by a transactional SQLite adapter.
abstract interface class StoragePort {
  bool get isOpen;
  int get schemaVersion;

  void open();
  void close();

  T runInTransaction<T>(T Function(StorageTransaction tx) action);
  List<StorageRow> select(String sql, [List<Object?> parameters = const []]);

  /// Writes a consistent point-in-time snapshot of the database to [targetPath].
  void backupTo(String targetPath);
}

/// Read-only summary of a locally stored account for shell navigation and tabs.
final class AccountSummary {
  const AccountSummary({
    required this.accountKey,
    required this.region,
    required this.alias,
    this.activeSnapshotId,
    this.lastSyncedAtUtc,
  });

  final AccountKey accountKey;
  final Region region;
  final String alias;
  final String? activeSnapshotId;
  final DateTime? lastSyncedAtUtc;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AccountSummary &&
          other.accountKey == accountKey &&
          other.region == region &&
          other.alias == alias &&
          other.activeSnapshotId == activeSnapshotId &&
          other.lastSyncedAtUtc == lastSyncedAtUtc;

  @override
  int get hashCode => Object.hash(
        accountKey,
        region,
        alias,
        activeSnapshotId,
        lastSyncedAtUtc,
      );
}

/// Minimal account listing port consumed by the desktop shell.
abstract interface class AccountSummaryPort {
  List<AccountSummary> listAccounts();
  AccountKey? loadActiveAccountKey();
  void saveActiveAccountKey(AccountKey? accountKey);
}

/// User-selected theme preference.
enum ThemePreference {
  system,
  light,
  dark,
}

/// Persistence port for shell-level display preferences.
abstract interface class AppPreferencesPort {
  ThemePreference loadThemePreference();
  void saveThemePreference(ThemePreference preference);
}
