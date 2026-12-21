// SPDX-License-Identifier: AGPL-3.0-only

/// Public entrypoint for SHEBA's three-layer account identity, immutable
/// snapshot storage, plan revision & execution ledger, and portable archive
/// verification (`P1.01`).
library;

export 'src/classification_projection.dart';
export 'src/diff/snapshot_diff.dart';
export 'src/identity.dart';
export 'src/import/decoder.dart';
export 'src/import/models.dart';
export 'src/import/normalizer.dart';
export 'src/import/validator.dart';
export 'src/migrations.dart';
export 'src/portability.dart';
export 'src/report/account_report.dart';
export 'src/snapshot.dart';
export 'src/sqlite_port.dart';
export 'src/store.dart';
