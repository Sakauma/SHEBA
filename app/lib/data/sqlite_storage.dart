// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:sheba_contracts/sheba_contracts.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

/// Transactional SQLite desktop adapter implementing [StoragePort].
///
/// Supports both portable on-disk databases (`<portableRoot>/userdata/sheba.db`)
/// and in-memory databases for isolated tests.
final class ShebaSqliteStorage implements StoragePort {
  ShebaSqliteStorage._({
    required this.databasePath,
    required List<StorageMigration> migrations,
  }) : _migrations = List<StorageMigration>.unmodifiable(
          List<StorageMigration>.of(migrations)
            ..sort((a, b) => a.version.compareTo(b.version)),
        ) {
    for (var i = 1; i < _migrations.length; i++) {
      if (_migrations[i].version == _migrations[i - 1].version) {
        throw ArgumentError(
          'Duplicate migration version: ${_migrations[i].version}',
        );
      }
    }
  }

  factory ShebaSqliteStorage.inMemory({
    List<StorageMigration> migrations = const [],
  }) {
    return ShebaSqliteStorage._(databasePath: null, migrations: migrations);
  }

  factory ShebaSqliteStorage.file({
    required String databasePath,
    List<StorageMigration> migrations = const [],
  }) {
    if (databasePath.trim().isEmpty) {
      throw const FormatException('databasePath must not be empty');
    }
    return ShebaSqliteStorage._(
      databasePath: databasePath,
      migrations: migrations,
    );
  }

  final String? databasePath;
  final List<StorageMigration> _migrations;

  sql.Database? _db;
  int _schemaVersion = 0;

  @override
  bool get isOpen => _db != null;

  @override
  int get schemaVersion => _schemaVersion;

  @override
  void open() {
    if (_db != null) {
      return;
    }

    final sql.Database db;
    try {
      if (databasePath == null) {
        db = sql.sqlite3.openInMemory();
      } else {
        final file = File(databasePath!);
        final parent = file.parent;
        if (!parent.existsSync()) {
          parent.createSync(recursive: true);
        }
        db = sql.sqlite3.open(databasePath!);
      }
    } catch (error) {
      throw ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '无法打开本地数据目录',
        nextAction: '请选择可写的数据目录后重试',
        diagnosticDetail: 'sqlite_open_failed: ${error.runtimeType}',
        causeCode: 'sqlite_open_failed',
      );
    }

    try {
      db.execute('PRAGMA foreign_keys = ON;');
      db.execute('PRAGMA busy_timeout = 5000;');
      if (databasePath != null) {
        db.execute('PRAGMA journal_mode = WAL;');
      }
      db.execute('''
        CREATE TABLE IF NOT EXISTS sheba_schema_migrations (
          version INTEGER PRIMARY KEY,
          description TEXT NOT NULL,
          applied_at_utc TEXT NOT NULL
        );
      ''');

      _db = db;
      _schemaVersion = _readCurrentSchemaVersion(db);
      _applyPendingMigrations(db);
    } catch (error) {
      _db = null;
      db.close();
      if (error is ShebaError) {
        rethrow;
      }
      throw ShebaError(
        kind: ShebaFailureKind.storageFailure,
        summary: '本地数据库初始化或迁移失败，已保持原有状态',
        nextAction: '检查数据目录权限或恢复备份',
        diagnosticDetail: 'sqlite_migration_failed: ${error.runtimeType}',
        causeCode: 'sqlite_migration_failed',
      );
    }
  }

  @override
  void close() {
    final db = _db;
    if (db == null) {
      return;
    }
    _db = null;
    db.close();
  }

  @override
  T runInTransaction<T>(T Function(StorageTransaction tx) action) {
    final db = _requireDb();
    db.execute('BEGIN IMMEDIATE;');
    try {
      final tx = _SqliteTransaction(db);
      final result = action(tx);
      db.execute('COMMIT;');
      return result;
    } catch (_) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {
        // Preserve original failure if SQLite already rolled back.
      }
      rethrow;
    }
  }

  @override
  List<StorageRow> select(
    String sqlQuery, [
    List<Object?> parameters = const [],
  ]) {
    final db = _requireDb();
    return _rowsFromResultSet(db.select(sqlQuery, parameters));
  }

  @override
  void backupTo(String targetPath) {
    final db = _requireDb();
    if (targetPath.trim().isEmpty) {
      throw const FormatException('targetPath must not be empty');
    }
    final targetFile = File(targetPath);
    if (!targetFile.parent.existsSync()) {
      targetFile.parent.createSync(recursive: true);
    }
    if (targetFile.existsSync()) {
      targetFile.deleteSync();
    }
    final escapedPath = targetPath.replaceAll("'", "''");
    db.execute("VACUUM INTO '$escapedPath';");
  }

  sql.Database _requireDb() {
    final db = _db;
    if (db == null) {
      throw StateError('ShebaSqliteStorage must be opened before use');
    }
    return db;
  }

  int _readCurrentSchemaVersion(sql.Database db) {
    final rows = db.select(
      'SELECT COALESCE(MAX(version), 0) AS version FROM sheba_schema_migrations;',
    );
    return (rows.first['version'] as int?) ?? 0;
  }

  void _applyPendingMigrations(sql.Database db) {
    for (final migration in _migrations) {
      if (migration.version <= _schemaVersion) {
        continue;
      }
      runInTransaction<void>((tx) {
        for (final statement in migration.statements) {
          tx.execute(statement);
        }
        tx.execute(
          '''
          INSERT INTO sheba_schema_migrations (version, description, applied_at_utc)
          VALUES (?, ?, ?);
          ''',
          [
            migration.version,
            migration.description,
            DateTime.now().toUtc().toIso8601String(),
          ],
        );
      });
      _schemaVersion = migration.version;
    }
  }

  static List<StorageRow> _rowsFromResultSet(sql.ResultSet resultSet) {
    final columns = resultSet.columnNames;
    return [
      for (final row in resultSet)
        {for (final col in columns) col: row[col]},
    ];
  }
}

final class _SqliteTransaction implements StorageTransaction {
  _SqliteTransaction(this._db);

  final sql.Database _db;

  @override
  void execute(String sqlQuery, [List<Object?> parameters = const []]) {
    _db.execute(sqlQuery, parameters);
  }

  @override
  List<StorageRow> select(
    String sqlQuery, [
    List<Object?> parameters = const [],
  ]) {
    return ShebaSqliteStorage._rowsFromResultSet(
      _db.select(sqlQuery, parameters),
    );
  }
}
